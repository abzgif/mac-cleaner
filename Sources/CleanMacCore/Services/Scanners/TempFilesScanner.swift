import Foundation
import Darwin

/// Scans macOS user temporary directories (`$TMPDIR` / `DARWIN_USER_TEMP_DIR`, `DARWIN_USER_CACHE_DIR`, and user-owned `/tmp` items)
/// for stale temporary files while skipping active or recently modified files (< 1 hour old) and protected paths.
public final class TempFilesScanner: Scannable, Sendable {
    public let category: ScanCategory = .tempFiles
    
    /// Minimum age in seconds before a temporary file is considered stale and safe to clean (default: 1 hour).
    public let staleAgeSeconds: TimeInterval
    
    public init(staleAgeSeconds: TimeInterval = 3600) {
        self.staleAgeSeconds = staleAgeSeconds
    }
    
    public func scan(onFoundItem: (@Sendable (ScannedItem) -> Void)?) async throws -> [ScannedItem] {
        var results: [ScannedItem] = []
        let fileManager = FileManager.default
        let currentUID = getuid()
        let cutoffDate = Date().addingTimeInterval(-staleAgeSeconds)
        
        var scanTargets: [(label: String, url: URL, requireOwnershipCheck: Bool)] = []
        
        // 1. User's Darwin Temp Directory (/var/folders/.../T)
        let userTempURL = fileManager.temporaryDirectory.standardizedFileURL
        scanTargets.append(("Temp", userTempURL, false))
        
        // 2. User's Darwin Cache Directory (/var/folders/.../C)
        if let darwinCacheURL = Self.darwinUserCacheDirectory(),
           darwinCacheURL.standardizedFileURL.path != userTempURL.path {
            scanTargets.append(("Darwin Cache", darwinCacheURL, false))
        }
        
        // 3. System /tmp (strictly user-owned items only)
        let sysTmp = URL(fileURLWithPath: "/private/tmp").standardizedFileURL
        scanTargets.append(("System Temp", sysTmp, true))
        
        var seenPaths = Set<String>()
        
        for target in scanTargets {
            if Task.isCancelled { break }
            let dirPath = target.url.resolvingSymlinksInPath().path
            guard seenPaths.insert(dirPath).inserted,
                  fileManager.fileExists(atPath: dirPath),
                  fileManager.isReadableFile(atPath: dirPath) else {
                continue
            }
            
            let contents = (try? fileManager.contentsOfDirectory(
                at: target.url,
                includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey],
                options: []
            )) ?? []
            
            for itemURL in contents {
                if Task.isCancelled { break }
                
                let name = itemURL.lastPathComponent
                let nameLower = name.lowercased()
                
                // Skip sockets, Apple system launchd/IPC files, and CleanMac's own updater staging dirs
                if nameLower.hasPrefix("com.apple.") ||
                   nameLower.hasPrefix("cleanmac") ||
                   nameLower.hasPrefix("powerlog") ||
                   nameLower == "temporaryitems" ||
                   nameLower == ".ds_store" {
                    continue
                }
                
                // Verify ownership and skip special files (sockets/pipes/symlinks)
                var st = stat()
                guard lstat(itemURL.path, &st) == 0 else { continue }
                let mode = st.st_mode & S_IFMT
                guard mode == S_IFREG || mode == S_IFDIR else { continue }
                if target.requireOwnershipCheck && st.st_uid != currentUID {
                    continue
                }
                
                // Skip active or recently modified temp files (< staleAgeSeconds)
                let modDate = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                if modDate > cutoffDate {
                    continue
                }
                
                // Respect SafetyPolicy & running apps
                if SafetyPolicy.shared.isProtectedCacheOrAppPath(itemURL.path) ||
                   SafetyPolicy.shared.isBelongingToRunningApp(path: itemURL.path) {
                    continue
                }
                if case .failure = SafetyPolicy.shared.validateDeletionSafety(for: itemURL.path) {
                    continue
                }
                
                let measured = DiskSizingEngine.measure(url: itemURL)
                guard measured.effectiveBytes > 1024 * 64 else { continue } // > 64 KB
                
                let item = ScannedItem(
                    url: itemURL,
                    displayName: "\(target.label): \(name)",
                    size: measured.effectiveBytes,
                    category: category,
                    modificationDate: modDate,
                    isSelected: true
                )
                results.append(item)
                onFoundItem?(item)
            }
        }
        
        return results.sorted { $0.size > $1.size }
    }
    
    /// Queries `_CS_DARWIN_USER_CACHE_DIR` via POSIX `confstr`.
    private static func darwinUserCacheDirectory() -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let len = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
        guard len > 0 else { return nil }
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        let path = String(decoding: bytes, as: UTF8.self)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }
}
