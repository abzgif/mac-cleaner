import Foundation
import Darwin

/// Detailed disk usage measurement returned by `DiskSizingEngine`.
public struct DiskSizeResult: Sendable, Equatable {
    /// Actual physical bytes allocated on disk (`st_blocks * 512`), matching Finder "on disk" and `du`.
    public let allocatedBytes: Int64
    /// Logical file size sum (`st_size`).
    public let logicalBytes: Int64
    /// Total number of regular files counted.
    public let fileCount: Int
    /// Number of directories or entries that could not be read due to macOS TCC/permission restrictions.
    public let inaccessibleCount: Int
    
    public static let zero = DiskSizeResult(allocatedBytes: 0, logicalBytes: 0, fileCount: 0, inaccessibleCount: 0)
    
    public init(allocatedBytes: Int64, logicalBytes: Int64, fileCount: Int, inaccessibleCount: Int) {
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.fileCount = fileCount
        self.inaccessibleCount = inaccessibleCount
    }
    
    /// Best user-facing byte size: uses physical allocated size on APFS, falling back to logical size for tiny inline files.
    public var effectiveBytes: Int64 {
        if allocatedBytes > 0 {
            return allocatedBytes
        }
        return logicalBytes
    }
    
    /// Indicates the directory was blocked by macOS permissions (e.g. Full Disk Access required).
    public var isPermissionBlocked: Bool {
        inaccessibleCount > 0 && fileCount == 0 && allocatedBytes == 0 && logicalBytes == 0
    }
}

/// High-accuracy, POSIX `fts`-based disk size calculator for macOS APFS/HFS+.
///
/// Unlike `FileManager.enumerator` with `.skipsPackageDescendants` and `.skipsHiddenFiles`, this engine:
/// - Descends into packages (`.app`, `.framework`, `.appex`, `.bundle`, `.xcarchive`, etc.)
/// - Includes hidden files and hidden directories (`.cache`, `.Trash`, `.git`, WAL/SHM databases, etc.)
/// - Never follows symlinks (`FTS_PHYSICAL`), preventing infinite loops and double-counting
/// - Deduplicates hardlinks via `(st_dev, st_ino)` so hardlinked files are counted once
/// - Ignores cloud-only dataless placeholders (`SF_DATALESS`) that occupy 0 bytes locally
/// - Tracks permission errors (`inaccessibleCount`) so TCC-protected containers are surfaced clearly instead of silently showing 0 B
public enum DiskSizingEngine: Sendable {
    
    private struct InodeKey: Hashable {
        let dev: dev_t
        let ino: ino_t
    }
    
    /// Measures a file or directory tree accurately using POSIX `lstat` and `fts_open`.
    public static func measure(url: URL) -> DiskSizeResult {
        return measure(path: url.path)
    }
    
    /// Measures a file or directory tree at the given filesystem path.
    public static func measure(path: String) -> DiskSizeResult {
        guard !path.isEmpty else { return .zero }
        
        var rootStat = stat()
        guard lstat(path, &rootStat) == 0 else {
            let err = errno
            if err == EACCES || err == EPERM {
                return DiskSizeResult(allocatedBytes: 0, logicalBytes: 0, fileCount: 0, inaccessibleCount: 1)
            }
            return .zero
        }
        
        let mode = rootStat.st_mode & S_IFMT
        
        // Symlink: count only the symlink's own metadata size (never follow)
        if mode == S_IFLNK {
            let alloc = Int64(rootStat.st_blocks) * 512
            let logical = Int64(rootStat.st_size)
            return DiskSizeResult(allocatedBytes: alloc, logicalBytes: logical, fileCount: 1, inaccessibleCount: 0)
        }
        
        // Single regular file
        if mode == S_IFREG {
            if isDatalessCloudFile(rootStat) {
                return DiskSizeResult(allocatedBytes: 0, logicalBytes: 0, fileCount: 1, inaccessibleCount: 0)
            }
            let alloc = Int64(rootStat.st_blocks) * 512
            let logical = Int64(rootStat.st_size)
            return DiskSizeResult(allocatedBytes: alloc, logicalBytes: logical, fileCount: 1, inaccessibleCount: 0)
        }
        
        // Non-directory special file (FIFO, socket, device)
        if mode != S_IFDIR {
            return .zero
        }
        
        // Directory tree traversal using POSIX fts_open (fast, physical, no symlink following, stays on same device)
        return path.withCString { cPath -> DiskSizeResult in
            var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]
            defer {
                if let ptr = paths[0] {
                    free(ptr)
                }
            }
            
            guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
                let err = errno
                if err == EACCES || err == EPERM {
                    return DiskSizeResult(allocatedBytes: 0, logicalBytes: 0, fileCount: 0, inaccessibleCount: 1)
                }
                return .zero
            }
            defer { fts_close(fts) }
            
            var totalAllocated: Int64 = 0
            var totalLogical: Int64 = 0
            var fileCount: Int = 0
            var inaccessibleCount: Int = 0
            var seenHardlinks = Set<InodeKey>()
            
            while let entryPtr = fts_read(fts) {
                let info = Int32(entryPtr.pointee.fts_info)
                
                switch info {
                case FTS_F:
                    guard let st = entryPtr.pointee.fts_statp?.pointee else { continue }
                    
                    // Skip iCloud/FileProvider dataless placeholders occupying 0 bytes on local disk
                    if isDatalessCloudFile(st) {
                        continue
                    }
                    
                    // Deduplicate hardlinks (nlink > 1)
                    if st.st_nlink > 1 {
                        let key = InodeKey(dev: st.st_dev, ino: st.st_ino)
                        if !seenHardlinks.insert(key).inserted {
                            continue
                        }
                    }
                    
                    let alloc = Int64(st.st_blocks) * 512
                    let logical = Int64(st.st_size)
                    
                    // For sparse files (e.g. VM/AVD disk images), st_blocks*512 is the true physical usage.
                    // For tiny inline files where APFS stores data inside the inode (st_blocks == 0, st_size > 0),
                    // use logical size so small files aren't reported as 0 B.
                    totalAllocated += (alloc > 0 ? alloc : logical)
                    totalLogical += logical
                    fileCount += 1
                    
                case FTS_SL, FTS_SLNONE:
                    // Symlinks take negligible metadata space and must not be followed
                    continue
                    
                case FTS_DNR, FTS_ERR, FTS_NS:
                    let err = entryPtr.pointee.fts_errno
                    if err == EACCES || err == EPERM {
                        inaccessibleCount += 1
                    }
                    
                default:
                    continue
                }
            }
            
            return DiskSizeResult(
                allocatedBytes: totalAllocated,
                logicalBytes: totalLogical,
                fileCount: fileCount,
                inaccessibleCount: inaccessibleCount
            )
        }
    }
    
    /// Checks whether a file is an iCloud / FileProvider dataless placeholder (0 bytes on local disk).
    @inline(__always)
    private static func isDatalessCloudFile(_ st: stat) -> Bool {
        // SF_DATALESS = 0x40000000 on macOS
        let datalessFlag: UInt32 = 0x40000000
        return (st.st_flags & datalessFlag) != 0
    }
}
