import Foundation

/// Protocol defining the contract for category-specific file scanners.
public protocol Scannable: Sendable {
    /// The specific category of system junk this scanner inspects.
    var category: ScanCategory { get }
    
    /// Executes the scan asynchronously, streaming found items via a progress closure.
    ///
    /// - Parameter onFoundItem: Closure called whenever a matching junk item is discovered.
    /// - Returns: Complete list of all discovered scanned items.
    func scan(onFoundItem: (@Sendable (ScannedItem) -> Void)?) async throws -> [ScannedItem]
}

/// Helper methods for scanners to calculate folder sizes and inspect filesystem metadata safely.
public enum ScannerHelper {
    
    /// Calculates the accurate physical disk size of a file or directory tree in bytes.
    /// Properly descends into packages (`.app`, `.framework`, etc.), includes hidden files,
    /// deduplicates hardlinks, and ignores symlinks and iCloud dataless placeholders.
    public static func size(of url: URL) -> Int64 {
        return DiskSizingEngine.measure(url: url).effectiveBytes
    }
    
    /// Returns full disk measurement including file count and permission-blocked count.
    public static func detailedSize(of url: URL) -> DiskSizeResult {
        return DiskSizingEngine.measure(url: url)
    }
    
    /// Retrieves the last modification date of an item.
    public static func modificationDate(of url: URL) -> Date? {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let date = attrs[.modificationDate] as? Date {
            return date
        }
        return nil
    }
}
