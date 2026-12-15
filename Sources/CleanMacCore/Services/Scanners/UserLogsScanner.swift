import Foundation

/// Scans user diagnostic logs, crash reports, and sandboxed app container logs while skipping active apps and protected tools.
public final class UserLogsScanner: Scannable, Sendable {
    public let category: ScanCategory = .userLogs
    
    public init() {}
    
    public func scan(onFoundItem: (@Sendable (ScannedItem) -> Void)?) async throws -> [ScannedItem] {
        var results: [ScannedItem] = []
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        
        let targetDirectories: [URL] = [
            home.appendingPathComponent("Library/Logs"),
            home.appendingPathComponent("Library/Application Support/CrashReporter")
        ]
        
        for baseDir in targetDirectories {
            guard fileManager.fileExists(atPath: baseDir.path),
                  fileManager.isReadableFile(atPath: baseDir.path) else { continue }
            
            let contents = (try? fileManager.contentsOfDirectory(
                at: baseDir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            
            for itemURL in contents {
                if Task.isCancelled { break }
                
                if SafetyPolicy.shared.isProtectedCacheOrAppPath(itemURL.path) ||
                   SafetyPolicy.shared.isBelongingToRunningApp(path: itemURL.path) {
                    continue
                }
                
                let size = DiskSizingEngine.measure(url: itemURL).effectiveBytes
                guard size > 1024 * 10 else { continue }
                
                let modDate = ScannerHelper.modificationDate(of: itemURL)
                let item = ScannedItem(
                    url: itemURL,
                    displayName: itemURL.lastPathComponent,
                    size: size,
                    category: category,
                    modificationDate: modDate,
                    isSelected: true
                )
                results.append(item)
                onFoundItem?(item)
            }
        }
        
        // Also scan sandboxed app container logs (~/Library/Containers/<bundleID>/Data/Library/Logs)
        let containersDir = home.appendingPathComponent("Library/Containers")
        if fileManager.fileExists(atPath: containersDir.path),
           fileManager.isReadableFile(atPath: containersDir.path),
           let containers = try? fileManager.contentsOfDirectory(
               at: containersDir,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            for containerURL in containers {
                if Task.isCancelled { break }
                let bundleName = containerURL.lastPathComponent
                if bundleName.lowercased().hasPrefix("com.apple.") { continue }
                
                let logURL = containerURL.appendingPathComponent("Data/Library/Logs")
                guard fileManager.fileExists(atPath: logURL.path),
                      fileManager.isReadableFile(atPath: logURL.path) else { continue }
                
                if SafetyPolicy.shared.isProtectedCacheOrAppPath(logURL.path) ||
                   SafetyPolicy.shared.isBelongingToRunningApp(path: logURL.path) {
                    continue
                }
                
                let size = DiskSizingEngine.measure(url: logURL).effectiveBytes
                guard size > 1024 * 64 else { continue } // > 64 KB
                
                let modDate = ScannerHelper.modificationDate(of: logURL)
                let item = ScannedItem(
                    url: logURL,
                    displayName: "Container Logs: \(bundleName)",
                    size: size,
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
}
