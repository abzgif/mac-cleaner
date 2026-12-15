import Foundation

/// Scans cache directories across ALL profiles for major macOS web browsers
/// (Safari, Chrome, Brave, Edge, Arc, Vivaldi, Opera, Firefox, Zen) without touching logins, cookies, or history.
public final class BrowserCachesScanner: Scannable, Sendable {
    public let category: ScanCategory = .browserCaches
    
    public init() {}
    
    public func scan(onFoundItem: (@Sendable (ScannedItem) -> Void)?) async throws -> [ScannedItem] {
        var results: [ScannedItem] = []
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        
        // 1. Direct single-folder browser cache roots
        let directTargets: [(name: String, path: URL)] = [
            ("Safari Cache", home.appendingPathComponent("Library/Caches/com.apple.Safari")),
            ("Safari Container Cache", home.appendingPathComponent("Library/Containers/com.apple.Safari/Data/Library/Caches")),
            ("Firefox Profiles Cache", home.appendingPathComponent("Library/Caches/Firefox/Profiles")),
            ("Zen Browser Cache", home.appendingPathComponent("Library/Caches/zen/Profiles")),
            ("Arc Browser Cache", home.appendingPathComponent("Library/Caches/company.thebrowser.Browser")),
            ("Opera Browser Cache", home.appendingPathComponent("Library/Caches/com.operasoftware.Opera"))
        ]
        
        for target in directTargets {
            if Task.isCancelled { break }
            appendIfValid(name: target.name, url: target.path, results: &results, onFoundItem: onFoundItem)
        }
        
        // 2. Chromium-based multi-profile browsers (discovers Default, Profile 1, Profile 2, Guest Profile, etc.)
        let chromiumRoots: [(browserName: String, cacheBase: URL, appSupportBase: URL)] = [
            (
                "Google Chrome",
                home.appendingPathComponent("Library/Caches/Google/Chrome"),
                home.appendingPathComponent("Library/Application Support/Google/Chrome")
            ),
            (
                "Brave Browser",
                home.appendingPathComponent("Library/Caches/BraveSoftware/Brave-Browser"),
                home.appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser")
            ),
            (
                "Microsoft Edge",
                home.appendingPathComponent("Library/Caches/Microsoft Edge"),
                home.appendingPathComponent("Library/Application Support/Microsoft Edge")
            ),
            (
                "Vivaldi",
                home.appendingPathComponent("Library/Caches/Vivaldi"),
                home.appendingPathComponent("Library/Application Support/Vivaldi")
            )
        ]
        
        let chromiumCacheSubdirs = ["Cache", "Code Cache", "GPUCache"]
        
        for browser in chromiumRoots {
            if Task.isCancelled { break }
            guard fileManager.fileExists(atPath: browser.cacheBase.path),
                  fileManager.isReadableFile(atPath: browser.cacheBase.path) else {
                continue
            }
            
            if SafetyPolicy.shared.isBelongingToRunningApp(path: browser.cacheBase.path) {
                continue
            }
            
            let profileDirs = (try? fileManager.contentsOfDirectory(
                at: browser.cacheBase,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            
            for profileDir in profileDirs {
                if Task.isCancelled { break }
                let profileName = profileDir.lastPathComponent
                let isProfile = profileName == "Default" ||
                                profileName.hasPrefix("Profile ") ||
                                profileName == "Guest Profile" ||
                                profileName == "System Profile"
                guard isProfile else { continue }
                
                for subdir in chromiumCacheSubdirs {
                    let targetURL = profileDir.appendingPathComponent(subdir)
                    let label = profileName == "Default"
                        ? "\(browser.browserName) \(subdir)"
                        : "\(browser.browserName) (\(profileName)) \(subdir)"
                    appendIfValid(name: label, url: targetURL, results: &results, onFoundItem: onFoundItem)
                }
            }
        }
        
        return results.sorted { $0.size > $1.size }
    }
    
    private func appendIfValid(
        name: String,
        url: URL,
        results: inout [ScannedItem],
        onFoundItem: (@Sendable (ScannedItem) -> Void)?
    ) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return }
        
        if SafetyPolicy.shared.isBelongingToRunningApp(path: url.path) {
            return
        }
        
        let measured = DiskSizingEngine.measure(url: url)
        if measured.isPermissionBlocked {
            let errorItem = ScannedItem(
                url: url,
                displayName: "\(name) (Locked)",
                size: 0,
                category: category,
                isSelected: false,
                accessError: "Grant Full Disk Access to scan"
            )
            results.append(errorItem)
            onFoundItem?(errorItem)
            return
        }
        
        guard measured.effectiveBytes > 1024 * 100 else { return } // > 100 KB
        
        let modDate = ScannerHelper.modificationDate(of: url)
        let item = ScannedItem(
            url: url,
            displayName: name,
            size: measured.effectiveBytes,
            category: category,
            modificationDate: modDate,
            isSelected: true
        )
        results.append(item)
        onFoundItem?(item)
    }
}
