import Foundation

/// Scans Xcode DerivedData, iOS/watchOS DeviceSupport, Archives, Device Logs, Xcode Caches, and Simulator Caches/Devices.
public final class XcodeJunkScanner: Scannable, Sendable {
    public let category: ScanCategory = .xcodeJunk
    
    public init() {}
    
    public func scan(onFoundItem: (@Sendable (ScannedItem) -> Void)?) async throws -> [ScannedItem] {
        var results: [ScannedItem] = []
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        
        let developerTargets: [(name: String, base: URL, expandSubdirs: Bool, selectByDefault: Bool, risk: String?)] = [
            ("Xcode DerivedData", home.appendingPathComponent("Library/Developer/Xcode/DerivedData"), true, true, nil),
            ("iOS DeviceSupport", home.appendingPathComponent("Library/Developer/Xcode/iOS DeviceSupport"), true, true, nil),
            ("watchOS DeviceSupport", home.appendingPathComponent("Library/Developer/Xcode/watchOS DeviceSupport"), true, true, nil),
            ("iOS Device Logs", home.appendingPathComponent("Library/Developer/Xcode/iOS Device Logs"), false, true, nil),
            ("Xcode Cache", home.appendingPathComponent("Library/Caches/com.apple.dt.Xcode"), false, true, nil),
            ("Simulator Caches", home.appendingPathComponent("Library/Developer/CoreSimulator/Caches"), false, true, nil),
            ("Xcode Archives", home.appendingPathComponent("Library/Developer/Xcode/Archives"), true, false, "App Archive")
        ]
        
        for target in developerTargets {
            if Task.isCancelled { break }
            guard fileManager.fileExists(atPath: target.base.path),
                  fileManager.isReadableFile(atPath: target.base.path) else { continue }
            
            if target.expandSubdirs {
                let subdirs = (try? fileManager.contentsOfDirectory(
                    at: target.base,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
                
                for itemURL in subdirs {
                    if Task.isCancelled { break }
                    
                    let size = DiskSizingEngine.measure(url: itemURL).effectiveBytes
                    guard size > 1024 * 1024 else { continue } // > 1 MB
                    
                    let modDate = ScannerHelper.modificationDate(of: itemURL)
                    let item = ScannedItem(
                        url: itemURL,
                        displayName: "\(target.name): \(itemURL.lastPathComponent)",
                        size: size,
                        category: category,
                        modificationDate: modDate,
                        isSelected: target.selectByDefault,
                        riskWarning: target.risk
                    )
                    results.append(item)
                    onFoundItem?(item)
                }
            } else {
                let size = DiskSizingEngine.measure(url: target.base).effectiveBytes
                guard size > 1024 * 1024 else { continue }
                
                let modDate = ScannerHelper.modificationDate(of: target.base)
                let item = ScannedItem(
                    url: target.base,
                    displayName: target.name,
                    size: size,
                    category: category,
                    modificationDate: modDate,
                    isSelected: target.selectByDefault,
                    riskWarning: target.risk
                )
                results.append(item)
                onFoundItem?(item)
            }
        }
        
        return results.sorted { $0.size > $1.size }
    }
}
