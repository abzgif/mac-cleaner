import Foundation
import AppKit

/// Scans installed macOS applications (including subfolder installations like JDownloader 2)
/// and accurately discovers ALL associated data: Group Containers, Containers, Application Support,
/// Caches, HTTPStorages, WebKit, Preferences, Saved Application State, Logs, Cookies, Application Scripts,
/// and LaunchAgents — with full POSIX APFS sizing and TCC permission-lock detection.
public final class AppUninstallerScanner: Sendable {
    
    public init() {}
    
    public func scanInstalledApps(
        onFoundApp: (@Sendable (AppItem) -> Void)? = nil
    ) async -> [AppItem] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        
        let appDirectories = [
            URL(fileURLWithPath: "/Applications"),
            home.appendingPathComponent("Applications")
        ]
        
        var discoveredAppURLs: [URL] = []
        for dir in appDirectories {
            collectAppBundles(in: dir, currentDepth: 0, maxDepth: 2, result: &discoveredAppURLs)
        }
        
        // Pre-list all Library directories ONCE so we don't repeat directory listings per app (huge speedup!)
        let libraryIndex = LibraryDirectoryIndex.build(home: home)
        
        let appItems: [AppItem] = await withTaskGroup(of: AppItem?.self) { group in
            for appURL in discoveredAppURLs {
                group.addTask {
                    if Task.isCancelled { return nil }
                    guard FileManager.default.fileExists(atPath: appURL.path) else { return nil }
                    
                    let appName = appURL.deletingPathExtension().lastPathComponent
                    let bundle = Bundle(url: appURL)
                    let bundleID = bundle?.bundleIdentifier
                    
                    // Skip Apple system apps and CleanMac itself
                    let isSystem = appURL.path.hasPrefix("/System") ||
                                   bundleID?.hasPrefix("com.apple.") == true ||
                                   bundleID == "com.cleanmac.app"
                    
                    let appSize = DiskSizingEngine.measure(url: appURL).effectiveBytes
                    let modDate = ScannerHelper.modificationDate(of: appURL)
                    let relatedItems = Self.findRelatedFiles(
                        for: appName,
                        bundleID: bundleID,
                        libraryIndex: libraryIndex
                    )
                    
                    let item = AppItem(
                        bundleIdentifier: bundleID,
                        name: appName,
                        bundleURL: appURL,
                        appSize: appSize,
                        relatedItems: relatedItems,
                        isSelected: false,
                        isSystemApp: isSystem,
                        modificationDate: modDate
                    )
                    onFoundApp?(item)
                    return item
                }
            }
            
            var collected: [AppItem] = []
            for await item in group {
                if let item = item {
                    collected.append(item)
                }
            }
            return collected
        }
        
        return appItems.sorted { $0.totalSize > $1.totalSize }
    }
    
    private func collectAppBundles(in directory: URL, currentDepth: Int, maxDepth: Int, result: inout [URL]) {
        guard currentDepth <= maxDepth else { return }
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path),
              fileManager.isReadableFile(atPath: directory.path),
              let contents = try? fileManager.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }
        
        for url in contents {
            if url.pathExtension.lowercased() == "app" {
                result.append(url)
            } else if currentDepth < maxDepth {
                var isDir: ObjCBool = false
                if fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    collectAppBundles(in: url, currentDepth: currentDepth + 1, maxDepth: maxDepth, result: &result)
                }
            }
        }
    }
    
    /// Pre-indexed contents of all macOS Library directories where apps store associated files.
    public struct LibraryDirectoryIndex: Sendable {
        public struct Entry: Sendable {
            public let url: URL
            public let category: ScanCategory
            public let nameLower: String
        }
        
        public let entries: [Entry]
        
        public static func build(home: URL) -> LibraryDirectoryIndex {
            let fileManager = FileManager.default
            let candidatePaths: [(category: ScanCategory, base: URL)] = [
                (.appLeftovers, home.appendingPathComponent("Library/Group Containers")),
                (.appLeftovers, home.appendingPathComponent("Library/Containers")),
                (.appLeftovers, home.appendingPathComponent("Library/Application Support")),
                (.systemCaches, home.appendingPathComponent("Library/Caches")),
                (.systemCaches, home.appendingPathComponent("Library/HTTPStorages")),
                (.systemCaches, home.appendingPathComponent("Library/WebKit")),
                (.appLeftovers, home.appendingPathComponent("Library/Preferences")),
                (.appLeftovers, home.appendingPathComponent("Library/Saved Application State")),
                (.userLogs, home.appendingPathComponent("Library/Logs")),
                (.appLeftovers, home.appendingPathComponent("Library/Application Scripts")),
                (.appLeftovers, home.appendingPathComponent("Library/Cookies")),
                (.appLeftovers, home.appendingPathComponent("Library/LaunchAgents"))
            ]
            
            var entries: [Entry] = []
            for (category, baseDir) in candidatePaths {
                guard fileManager.fileExists(atPath: baseDir.path),
                      fileManager.isReadableFile(atPath: baseDir.path),
                      let files = try? fileManager.contentsOfDirectory(
                          at: baseDir,
                          includingPropertiesForKeys: nil,
                          options: [.skipsHiddenFiles]
                      ) else {
                    continue
                }
                
                for fileURL in files {
                    entries.append(Entry(
                        url: fileURL,
                        category: category,
                        nameLower: fileURL.lastPathComponent.lowercased()
                    ))
                }
            }
            return LibraryDirectoryIndex(entries: entries)
        }
    }
    
    /// Matches a candidate filename in `~/Library/...` against an app's name and bundle ID,
    /// including macOS Team-ID prefixed Group Containers (e.g., `6N38VWS5BX.ru.keepcoder.Telegram`)
    /// and `group.` prefixed containers (e.g., `group.com.example.App`).
    public static func matchesApp(
        entryNameLower filename: String,
        appName: String,
        bundleID: String?
    ) -> Bool {
        let baseFilename = filename
            .replacingOccurrences(of: ".plist", with: "")
            .replacingOccurrences(of: ".savedstate", with: "")
            .replacingOccurrences(of: ".binarycookies", with: "")
        
        // Strip leading macOS Team ID (e.g., "6n38vws5bx.ru.keepcoder.telegram" -> "ru.keepcoder.telegram")
        // or "group." prefix (e.g., "group.com.foo.bar" -> "com.foo.bar")
        let strippedName: String = {
            if baseFilename.hasPrefix("group.") {
                return String(baseFilename.dropFirst(6))
            }
            if let dotIndex = baseFilename.firstIndex(of: ".") {
                let prefix = baseFilename[..<dotIndex]
                // Apple Team IDs are 10-character alphanumeric strings
                if prefix.count == 10 && prefix.allSatisfy({ $0.isLetter || $0.isNumber }) {
                    return String(baseFilename[baseFilename.index(after: dotIndex)...])
                }
            }
            return baseFilename
        }()
        
        if let bID = bundleID?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !bID.isEmpty {
            if baseFilename == bID ||
               baseFilename.hasPrefix(bID + ".") ||
               strippedName == bID ||
               strippedName.hasPrefix(bID + ".") ||
               baseFilename.hasSuffix("." + bID) {
                return true
            }
        }
        
        let appNameNormalized = appName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if appNameNormalized.count >= 3 {
            let compact = appNameNormalized.replacingOccurrences(of: " ", with: "")
            let hyphenated = appNameNormalized.replacingOccurrences(of: " ", with: "-")
            if baseFilename == appNameNormalized ||
               strippedName == appNameNormalized ||
               baseFilename.hasSuffix("." + compact) ||
               baseFilename.hasSuffix("." + hyphenated) ||
               strippedName.hasSuffix("." + compact) {
                return true
            }
        }
        
        return false
    }
    
    private static func findRelatedFiles(
        for appName: String,
        bundleID: String?,
        libraryIndex: LibraryDirectoryIndex
    ) -> [ScannedItem] {
        var related: [ScannedItem] = []
        
        for entry in libraryIndex.entries {
            guard matchesApp(entryNameLower: entry.nameLower, appName: appName, bundleID: bundleID) else {
                continue
            }
            
            let measured = DiskSizingEngine.measure(url: entry.url)
            let modDate = ScannerHelper.modificationDate(of: entry.url)
            let accessError: String? = measured.isPermissionBlocked
                ? "Locked (Grant Full Disk Access)"
                : (measured.inaccessibleCount > 0 ? "Partial access (\(measured.inaccessibleCount) locked)" : nil)
            
            related.append(
                ScannedItem(
                    url: entry.url,
                    displayName: entry.url.lastPathComponent,
                    size: measured.effectiveBytes,
                    category: entry.category,
                    modificationDate: modDate,
                    isSelected: true,
                    accessError: accessError,
                    parentAppName: appName
                )
            )
        }
        
        return related.sorted { $0.size > $1.size }
    }
}
