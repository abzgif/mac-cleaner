import Foundation

/// Analyzes storage distribution across directories using `DiskSizingEngine` (accurate APFS physical sizing,
/// including packages like `.app` bundles and hidden subdirectories) and builds a drillable space tree.
public final class SpaceAnalyzerService: Sendable {
    public static let shared = SpaceAnalyzerService()
    
    public init() {}
    
    /// Analyzes the direct contents of a directory and computes their exact physical disk sizes concurrently.
    public func analyzeDirectory(at directoryURL: URL, includeHidden: Bool = true) async -> SpaceItem {
        return await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let keys: [URLResourceKey] = [.isDirectoryKey, .nameKey, .isPackageKey, .isSymbolicLinkKey]
            let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
            
            guard let contents = try? fm.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: keys,
                options: options
            ) else {
                return SpaceItem(name: directoryURL.lastPathComponent, url: directoryURL, size: 0, isDirectory: true)
            }
            
            var childNodes: [SpaceItem] = await withTaskGroup(of: SpaceItem?.self) { group in
                for childURL in contents {
                    group.addTask {
                        let name = childURL.lastPathComponent
                        if name == ".DS_Store" { return nil }
                        
                        let values = try? childURL.resourceValues(forKeys: Set(keys))
                        let isSymlink = values?.isSymbolicLink ?? false
                        let isPackage = values?.isPackage ?? false
                        let isDir = (values?.isDirectory ?? false) && !isPackage && !isSymlink
                        
                        // Use DiskSizingEngine for EVERY item (packages, folders, and regular files)
                        // so `.app` bundles and hidden subfolders are sized accurately!
                        let size = DiskSizingEngine.measure(url: childURL).effectiveBytes
                        
                        return SpaceItem(
                            name: values?.name ?? name,
                            url: childURL,
                            size: size,
                            isDirectory: isDir
                        )
                    }
                }
                
                var collected: [SpaceItem] = []
                for await node in group {
                    if let node = node {
                        collected.append(node)
                    }
                }
                return collected
            }
            
            let totalDirectorySize = childNodes.reduce(0) { $0 + $1.size }
            
            // Sort children descending by size
            childNodes.sort { $0.size > $1.size }
            
            // Compute percentage relative to total
            let nonZeroTotal = max(totalDirectorySize, 1)
            for idx in childNodes.indices {
                childNodes[idx].percentage = Double(childNodes[idx].size) / Double(nonZeroTotal)
            }
            
            return SpaceItem(
                name: directoryURL.lastPathComponent.isEmpty ? "/" : directoryURL.lastPathComponent,
                url: directoryURL,
                size: totalDirectorySize,
                isDirectory: true,
                children: childNodes,
                percentage: 1.0
            )
        }.value
    }
}
