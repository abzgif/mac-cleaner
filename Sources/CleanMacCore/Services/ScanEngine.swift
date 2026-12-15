import Foundation

/// Progress state emitted during a file system scan.
public struct ScanProgress: Sendable {
    public let currentCategory: ScanCategory
    public let statusMessage: String
    public let itemsFoundCount: Int
    public let bytesFound: Int64
    public let progressFraction: Double
    
    public init(
        currentCategory: ScanCategory,
        statusMessage: String,
        itemsFoundCount: Int,
        bytesFound: Int64,
        progressFraction: Double
    ) {
        self.currentCategory = currentCategory
        self.statusMessage = statusMessage
        self.itemsFoundCount = itemsFoundCount
        self.bytesFound = bytesFound
        self.progressFraction = progressFraction
    }
}

/// Thread-safe live accumulator for streaming scan progress counters.
private final class ScanProgressAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var itemCount: Int = 0
    private var byteCount: Int64 = 0
    
    func add(bytes: Int64) -> (items: Int, bytes: Int64) {
        lock.lock()
        defer { lock.unlock() }
        itemCount += 1
        byteCount += bytes
        return (itemCount, byteCount)
    }
    
    func snapshot() -> (items: Int, bytes: Int64) {
        lock.lock()
        defer { lock.unlock() }
        return (itemCount, byteCount)
    }
}

/// Orchestrates multi-category filesystem scans with async streaming and cancellation.
public final class ScanEngine: Sendable {
    public static let shared = ScanEngine()
    
    private let scanners: [ScanCategory: any Scannable]
    
    public init(scanners: [ScanCategory: any Scannable]? = nil) {
        if let custom = scanners {
            self.scanners = custom
        } else {
            self.scanners = [
                .systemCaches: SystemCachesScanner(),
                .tempFiles: TempFilesScanner(),
                .userLogs: UserLogsScanner(),
                .appLeftovers: AppLeftoversScanner(),
                .browserCaches: BrowserCachesScanner(),
                .xcodeJunk: XcodeJunkScanner(),
                .developerPackages: DeveloperEcosystemScanner(),
                .mailAttachments: MailAttachmentsScanner(),
                .downloads: DownloadsScanner(),
                .trash: TrashScanner(),
                .languageFiles: LanguageFilesScanner(),
                .largeOldFiles: LargeOldFilesScanner(),
                .duplicates: DuplicateFinderScanner()
            ]
        }
    }
    
    /// Executes a scan for the specified categories, streaming live progress without blocking.
    public func scan(
        categories: [ScanCategory],
        onProgress: (@Sendable (ScanProgress) -> Void)? = nil
    ) async -> ScanResult {
        let startTime = Date()
        var itemsByCategory: [ScanCategory: [ScannedItem]] = [:]
        var inaccessiblePaths: [String] = []
        let accumulator = ScanProgressAccumulator()
        
        let totalCategories = max(1, categories.count)
        
        for (index, category) in categories.enumerated() {
            if Task.isCancelled { break }
            
            guard let scanner = scanners[category] else { continue }
            
            let baseFraction = Double(index) / Double(totalCategories)
            let currentSnap = accumulator.snapshot()
            onProgress?(
                ScanProgress(
                    currentCategory: category,
                    statusMessage: "Scanning \(category.title)...",
                    itemsFoundCount: currentSnap.items,
                    bytesFound: currentSnap.bytes,
                    progressFraction: baseFraction
                )
            )
            
            do {
                let items = try await scanner.scan { item in
                    let updated = accumulator.add(bytes: item.size)
                    onProgress?(
                        ScanProgress(
                            currentCategory: category,
                            statusMessage: "Analyzing: \(item.displayName)",
                            itemsFoundCount: updated.items,
                            bytesFound: updated.bytes,
                            progressFraction: baseFraction + (0.8 / Double(totalCategories))
                        )
                    )
                }
                
                for item in items {
                    if let error = item.accessError {
                        inaccessiblePaths.append("\(item.path): \(error)")
                    }
                }
                
                itemsByCategory[category] = items
            } catch {
                inaccessiblePaths.append("Category \(category.title): \(error.localizedDescription)")
            }
        }
        
        let duration = Date().timeIntervalSince(startTime)
        
        return ScanResult(
            itemsByCategory: itemsByCategory,
            inaccessiblePaths: inaccessiblePaths,
            scanDuration: duration
        )
    }
}
