import Foundation

/// Scans safe user cache directories (`~/Library/Caches`, `~/Library/HTTPStorages`, `~/Library/WebKit`,
/// and sandboxed `~/Library/Containers/*/Data/Library/Caches`) while strictly preserving IDEs
/// (Android Studio, JetBrains), self-updating apps (JDownloader 2), package manager stores,
/// active running apps, and core Apple services.
public final class SystemCachesScanner: Scannable, Sendable {
    public let category: ScanCategory = .systemCaches
    
    /// Browser cache folder names handled separately by BrowserCachesScanner.
    private static let browserCacheFolders: Set<String> = [
        "com.apple.safari",
        "firefox",
        "microsoft edge",
        "bravesoftware",
        "company.thebrowser.browser",
        "vivaldi",
        "com.operasoftware.opera"
    ]
    
    /// Developer cache folders handled separately by XcodeJunkScanner / DeveloperEcosystemScanner.
    private static let developerCacheFolders: Set<String> = [
        "com.apple.dt.xcode",
        "org.swift.swiftpm",
        "cocoapods",
        "homebrew",
        "yarn",
        "pip",
        "typescript",
        "node-gyp",
        "org.carthage.carthagekit"
    ]
    
    public init() {}
    
    public func scan(onFoundItem: (@Sendable (ScannedItem) -> Void)?) async throws -> [ScannedItem] {
        var results: [ScannedItem] = []
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        
        // 1. Standard ~/Library/Caches
        let cachesDir = home.appendingPathComponent("Library/Caches")
        scanTopLevelCacheDirectory(
            baseDir: cachesDir,
            labelPrefix: nil,
            skipBrowserFolders: true,
            results: &results,
            onFoundItem: onFoundItem
        )
        
        // 2. ~/Library/HTTPStorages (safe URLSession network caches)
        let httpStoragesDir = home.appendingPathComponent("Library/HTTPStorages")
        scanTopLevelCacheDirectory(
            baseDir: httpStoragesDir,
            labelPrefix: "HTTP Cache",
            skipBrowserFolders: false,
            results: &results,
            onFoundItem: onFoundItem
        )
        
        // 3. ~/Library/WebKit (WKWebView caches)
        let webkitDir = home.appendingPathComponent("Library/WebKit")
        scanTopLevelCacheDirectory(
            baseDir: webkitDir,
            labelPrefix: "WebKit Cache",
            skipBrowserFolders: true,
            results: &results,
            onFoundItem: onFoundItem
        )
        
        // 4. Sandboxed app container caches (~/Library/Containers/<bundleID>/Data/Library/Caches)
        let containersDir = home.appendingPathComponent("Library/Containers")
        if fileManager.fileExists(atPath: containersDir.path),
           fileManager.isReadableFile(atPath: containersDir.path),
           let containers = try? fileManager.contentsOfDirectory(
               at: containersDir,
               includingPropertiesForKeys: [.isDirectoryKey],
               options: [.skipsHiddenFiles]
           ) {
            for containerURL in containers {
                if Task.isCancelled { break }
                let bundleName = containerURL.lastPathComponent
                let nameLower = bundleName.lowercased()
                
                if nameLower.hasPrefix("com.apple.") || Self.browserCacheFolders.contains(nameLower) {
                    continue
                }
                
                let containerCacheURL = containerURL.appendingPathComponent("Data/Library/Caches")
                guard fileManager.fileExists(atPath: containerCacheURL.path),
                      fileManager.isReadableFile(atPath: containerCacheURL.path) else {
                    continue
                }
                
                if SafetyPolicy.shared.isProtectedCacheOrAppPath(containerCacheURL.path) ||
                   SafetyPolicy.shared.isBelongingToRunningApp(path: containerCacheURL.path) {
                    continue
                }
                if case .failure = SafetyPolicy.shared.validateDeletionSafety(for: containerCacheURL.path) {
                    continue
                }
                
                let measured = DiskSizingEngine.measure(url: containerCacheURL)
                guard measured.effectiveBytes > 1024 * 256 else { continue } // > 256 KB
                
                let modDate = ScannerHelper.modificationDate(of: containerCacheURL)
                let item = ScannedItem(
                    url: containerCacheURL,
                    displayName: "Container Cache: \(bundleName)",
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
    
    private func scanTopLevelCacheDirectory(
        baseDir: URL,
        labelPrefix: String?,
        skipBrowserFolders: Bool,
        results: inout [ScannedItem],
        onFoundItem: (@Sendable (ScannedItem) -> Void)?
    ) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: baseDir.path),
              fileManager.isReadableFile(atPath: baseDir.path) else {
            return
        }
        
        let contents = (try? fileManager.contentsOfDirectory(
            at: baseDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        
        for itemURL in contents {
            if Task.isCancelled { break }
            
            let nameLower = itemURL.lastPathComponent.lowercased()
            
            // Handle ~/Library/Caches/Google carefully: Chrome is handled by BrowserCachesScanner,
            // AndroidStudio is protected by SafetyPolicy, so skip "google" top-level folder here.
            if skipBrowserFolders && (Self.browserCacheFolders.contains(nameLower) || nameLower == "google") {
                continue
            }
            
            if Self.developerCacheFolders.contains(nameLower) {
                continue
            }
            
            if SafetyPolicy.shared.isProtectedCacheOrAppPath(itemURL.path) {
                continue
            }
            
            if SafetyPolicy.shared.isBelongingToRunningApp(path: itemURL.path) {
                continue
            }
            
            if case .failure = SafetyPolicy.shared.validateDeletionSafety(for: itemURL.path) {
                continue
            }
            
            let measured = DiskSizingEngine.measure(url: itemURL)
            guard measured.effectiveBytes > 1024 * 100 else { continue } // > 100 KB
            
            let modDate = ScannerHelper.modificationDate(of: itemURL)
            let displayName = labelPrefix.map { "\($0): \(itemURL.lastPathComponent)" } ?? itemURL.lastPathComponent
            let item = ScannedItem(
                url: itemURL,
                displayName: displayName,
                size: measured.effectiveBytes,
                category: category,
                modificationDate: modDate,
                isSelected: true
            )
            results.append(item)
            onFoundItem?(item)
        }
    }
}
