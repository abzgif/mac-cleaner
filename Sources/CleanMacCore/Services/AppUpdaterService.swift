import Foundation
import AppKit
import Combine

/// Represents a GitHub Release returned by the GitHub REST API.
public struct GitHubRelease: Codable, Sendable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let htmlUrl: String
    public let publishedAt: String?
    public let assets: [GitHubAsset]
    
    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlUrl = "html_url"
        case publishedAt = "published_at"
        case assets
    }
    
    public var cleanVersion: String {
        Self.normalizeVersion(tagName)
    }
    
    public static func normalizeVersion(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }
}

public struct GitHubAsset: Codable, Sendable {
    public let name: String
    public let browserDownloadUrl: String
    public let size: Int64
    
    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadUrl = "browser_download_url"
        case size
    }
}

/// Parsed release metadata extracted from GitHub's rate-limit-free Atom feed (`releases.atom`).
public struct AtomReleaseEntry: Sendable, Equatable {
    public let tag: String
    public let version: String
    public let title: String
    public let notes: String
    public let htmlURL: URL
}

/// States for the in-app software updater.
public enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case updateAvailable(version: String, notes: String, downloadURL: URL, releasePageURL: URL)
    case downloading(version: String)
    case installing(version: String)
    case failed(String)
}

/// Service and ViewModel that checks GitHub Releases (`abzgif/mac-cleaner`) for updates
/// without ever hitting GitHub REST API 403 rate-limit errors (uses rate-limit-free Atom feed
/// and `/releases/latest` web redirect first, with best-effort API enrichment).
@MainActor
public final class AppUpdaterViewModel: ObservableObject {
    public static let shared = AppUpdaterViewModel()
    
    public nonisolated static let repoOwner = "abzgif"
    public nonisolated static let repoName = "mac-cleaner"
    public nonisolated static let fallbackVersion = "1.2.0"
    public nonisolated static let fallbackBuild = "3"
    
    @Published public var state: UpdateState = .idle
    @Published public var autoCheckOnLaunch: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckOnLaunch, forKey: "CleanMac.autoCheckUpdates")
        }
    }
    @Published public var lastCheckedDate: Date? {
        didSet {
            if let date = lastCheckedDate {
                UserDefaults.standard.set(date, forKey: "CleanMac.lastUpdateCheckDate")
            }
        }
    }
    
    public var currentVersion: String {
        if let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, !ver.isEmpty {
            return ver
        }
        return Self.fallbackVersion
    }
    
    public var currentBuild: String {
        if let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String, !build.isEmpty {
            return build
        }
        return Self.fallbackBuild
    }
    
    public init() {
        if UserDefaults.standard.object(forKey: "CleanMac.autoCheckUpdates") == nil {
            self.autoCheckOnLaunch = true
        } else {
            self.autoCheckOnLaunch = UserDefaults.standard.bool(forKey: "CleanMac.autoCheckUpdates")
        }
        self.lastCheckedDate = UserDefaults.standard.object(forKey: "CleanMac.lastUpdateCheckDate") as? Date
    }
    
    private nonisolated static func githubURL(host: String = "github.com", path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        return components.url
    }
    
    /// Checks GitHub Releases using rate-limit-free endpoints (Atom feed + `/releases/latest` redirect)
    /// so shared IPs never fail with HTTP 403 rate-limit errors.
    public func checkForUpdates() {
        guard state != .checking else { return }
        state = .checking
        
        let currentVer = self.currentVersion
        let repoPath = "/\(Self.repoOwner)/\(Self.repoName)"
        
        guard let atomURL = Self.githubURL(path: "\(repoPath)/releases.atom"),
              let webLatestURL = Self.githubURL(path: "\(repoPath)/releases/latest"),
              let apiURL = Self.githubURL(host: "api.github.com", path: "/repos\(repoPath)/releases/latest") else {
            state = .failed("Invalid GitHub release URL.")
            return
        }
        
        Task { [weak self] in
            guard let self = self else { return }
            let ua = "CleanMac/\(currentVer)"
            
            // Strategy 1 (Primary, Zero Rate Limit): GitHub Releases Atom Feed
            if let atomEntry = await Self.fetchLatestFromAtomFeed(url: atomURL, userAgent: ua) {
                self.lastCheckedDate = Date()
                
                // Best-effort optional asset lookup via REST API (silently ignored if 403/429)
                let apiRelease = await Self.fetchOptionalAPIRelease(url: apiURL, userAgent: ua)
                let downloadURL = Self.preferredDownloadURL(
                    tag: atomEntry.tag,
                    version: atomEntry.version,
                    assets: apiRelease?.assets ?? []
                )
                let notes = (apiRelease?.body?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (atomEntry.notes.isEmpty ? "Bug fixes, accuracy improvements, and performance enhancements." : atomEntry.notes)
                
                if Self.isVersion(atomEntry.version, newerThan: currentVer) {
                    self.state = .updateAvailable(
                        version: atomEntry.version,
                        notes: notes,
                        downloadURL: downloadURL,
                        releasePageURL: atomEntry.htmlURL
                    )
                } else {
                    self.state = .upToDate(currentVersion: currentVer)
                }
                return
            }
            
            // Strategy 2 (Secondary, Zero Rate Limit): Follow /releases/latest web redirect
            if let redirectResult = await Self.fetchLatestFromWebRedirect(url: webLatestURL, userAgent: ua) {
                self.lastCheckedDate = Date()
                let downloadURL = Self.preferredDownloadURL(tag: redirectResult.tag, version: redirectResult.version, assets: [])
                if Self.isVersion(redirectResult.version, newerThan: currentVer) {
                    self.state = .updateAvailable(
                        version: redirectResult.version,
                        notes: "CleanMac v\(redirectResult.version) is ready to download and install from GitHub.",
                        downloadURL: downloadURL,
                        releasePageURL: redirectResult.releasePageURL
                    )
                } else {
                    self.state = .upToDate(currentVersion: currentVer)
                }
                return
            }
            
            // Strategy 3 (Last Resort): REST API
            if let apiRelease = await Self.fetchOptionalAPIRelease(url: apiURL, userAgent: ua) {
                self.lastCheckedDate = Date()
                let remoteVer = apiRelease.cleanVersion
                let downloadURL = Self.preferredDownloadURL(tag: apiRelease.tagName, version: remoteVer, assets: apiRelease.assets)
                let releasePage = URL(string: apiRelease.htmlUrl) ?? webLatestURL
                let notes = (apiRelease.body?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                    ?? "Bug fixes, accuracy improvements, and performance enhancements."
                
                if Self.isVersion(remoteVer, newerThan: currentVer) {
                    self.state = .updateAvailable(
                        version: remoteVer,
                        notes: notes,
                        downloadURL: downloadURL,
                        releasePageURL: releasePage
                    )
                } else {
                    self.state = .upToDate(currentVersion: currentVer)
                }
                return
            }
            
            self.state = .failed("Unable to reach GitHub Releases. Please check your internet connection and try again.")
        }
    }
    
    // MARK: - Rate-Limit-Free Fetchers
    
    private nonisolated static func fetchLatestFromAtomFeed(url: URL, userAgent: String) async -> AtomReleaseEntry? {
        var request = URLRequest(url: url)
        request.setValue("application/atom+xml, application/xml, text/xml", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 12
        
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            return nil
        }
        
        return parseLatestAtomRelease(from: data)
    }
    
    private nonisolated static func fetchLatestFromWebRedirect(url: URL, userAgent: String) async -> (tag: String, version: String, releasePageURL: URL)? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 12
        
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...399).contains(http.statusCode),
              let finalURL = http.url else {
            return nil
        }
        
        guard finalURL.path.contains("/releases/tag/") else { return nil }
        let tag = finalURL.lastPathComponent
        let version = GitHubRelease.normalizeVersion(tag)
        guard !version.isEmpty, version.lowercased() != "latest" else { return nil }
        return (tag, version, finalURL)
    }
    
    private nonisolated static func fetchOptionalAPIRelease(url: URL, userAgent: String) async -> GitHubRelease? {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 8
        
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            return nil
        }
        
        return try? JSONDecoder().decode(GitHubRelease.self, from: data)
    }
    
    private nonisolated static func preferredDownloadURL(tag: String, version: String, assets: [GitHubAsset]) -> URL {
        if let preferredAsset = assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) ??
                                assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }),
           let assetURL = URL(string: preferredAsset.browserDownloadUrl) {
            return assetURL
        }
        
        let repoPath = "/\(Self.repoOwner)/\(Self.repoName)"
        return Self.githubURL(path: "\(repoPath)/releases/download/\(tag)/CleanMac-\(version).zip")
            ?? Self.githubURL(path: "\(repoPath)/releases/latest/download/CleanMac.zip")!
    }
    
    /// Parses the first `<entry>` in a GitHub `releases.atom` XML feed into an `AtomReleaseEntry`.
    public nonisolated static func parseLatestAtomRelease(from data: Data) -> AtomReleaseEntry? {
        let delegate = GitHubAtomParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.firstEntry
    }
    
    /// Downloads the update archive from GitHub, extracts CleanMac.app, replaces the current app bundle, and relaunches automatically.
    public func downloadAndInstallUpdate(version: String, downloadURL: URL) {
        state = .downloading(version: version)
        
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let fileManager = FileManager.default
                let stagingDir = fileManager.temporaryDirectory.appendingPathComponent("CleanMacUpdate_\(UUID().uuidString)")
                try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                
                let repoPath = "/\(Self.repoOwner)/\(Self.repoName)"
                let fallbackURLs: [URL] = [
                    downloadURL,
                    Self.githubURL(path: "\(repoPath)/releases/latest/download/CleanMac.zip"),
                    Self.githubURL(path: "\(repoPath)/releases/download/v\(version)/CleanMac-\(version).dmg")
                ].compactMap { $0 }
                
                var downloadedTempURL: URL?
                var finalDownloadURL = downloadURL
                
                for candidateURL in fallbackURLs {
                    var req = URLRequest(url: candidateURL)
                    req.setValue("CleanMac/\(self.currentVersion)", forHTTPHeaderField: "User-Agent")
                    if let (tempURL, resp) = try? await URLSession.shared.download(for: req),
                       let http = resp as? HTTPURLResponse,
                       (200...299).contains(http.statusCode) {
                        downloadedTempURL = tempURL
                        finalDownloadURL = candidateURL
                        break
                    }
                }
                
                guard let tempFileURL = downloadedTempURL else {
                    throw NSError(domain: "CleanMacUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to download update package from GitHub."])
                }
                
                self.state = .installing(version: version)
                
                let isDMG = finalDownloadURL.pathExtension.lowercased() == "dmg"
                let archivePath = stagingDir.appendingPathComponent(isDMG ? "Update.dmg" : "Update.zip")
                try fileManager.moveItem(at: tempFileURL, to: archivePath)
                
                let extractDir = stagingDir.appendingPathComponent("Extracted")
                try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)
                
                let extractedAppURL: URL
                if isDMG {
                    extractedAppURL = try Self.extractAppFromDMG(dmgURL: archivePath, destinationDir: extractDir)
                } else {
                    extractedAppURL = try Self.extractAppFromZIP(zipURL: archivePath, destinationDir: extractDir)
                }
                
                // Remove quarantine flags so Gatekeeper allows launching the updated bundle
                let xattrProcess = Process()
                xattrProcess.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
                xattrProcess.arguments = ["-cr", extractedAppURL.path]
                try? xattrProcess.run()
                xattrProcess.waitUntilExit()
                
                let currentBundleURL = Bundle.main.bundleURL
                let targetAppURL: URL = currentBundleURL.pathExtension.lowercased() == "app"
                    ? currentBundleURL
                    : URL(fileURLWithPath: "/Applications/CleanMac.app")
                
                try Self.replaceAndRelaunch(newAppURL: extractedAppURL, targetAppURL: targetAppURL)
            } catch {
                self.state = .failed("Update installation failed: \(error.localizedDescription)")
            }
        }
    }
    
    /// Compares two semantic version strings (e.g. "1.2.0" vs "1.1.0").
    public nonisolated static func isVersion(_ remote: String, newerThan current: String) -> Bool {
        let remoteParts = remote.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let currentParts = current.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let maxCount = max(remoteParts.count, currentParts.count)
        
        for i in 0..<maxCount {
            let r = i < remoteParts.count ? remoteParts[i] : 0
            let c = i < currentParts.count ? currentParts[i] : 0
            if r > c { return true }
            if r < c { return false }
        }
        return false
    }
    
    // MARK: - Extraction & Replacement Helpers
    
    private nonisolated static func extractAppFromZIP(zipURL: URL, destinationDir: URL) throws -> URL {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipURL.path, destinationDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        
        guard ditto.terminationStatus == 0 else {
            throw NSError(domain: "CleanMacUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to unpack ZIP update archive."])
        }
        
        return try findAppBundle(in: destinationDir)
    }
    
    private nonisolated static func extractAppFromDMG(dmgURL: URL, destinationDir: URL) throws -> URL {
        let mountPoint = destinationDir.appendingPathComponent("mnt")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        
        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-mountpoint", mountPoint.path, "-nobrowse", "-readonly", "-quiet"]
        try attach.run()
        attach.waitUntilExit()
        
        defer {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mountPoint.path, "-force", "-quiet"]
            try? detach.run()
            detach.waitUntilExit()
        }
        
        let mountedApp = try findAppBundle(in: mountPoint)
        let copiedApp = destinationDir.appendingPathComponent("CleanMac.app")
        try FileManager.default.copyItem(at: mountedApp, to: copiedApp)
        return copiedApp
    }
    
    private nonisolated static func findAppBundle(in directory: URL) throws -> URL {
        let directCandidate = directory.appendingPathComponent("CleanMac.app")
        if FileManager.default.fileExists(atPath: directCandidate.path) {
            return directCandidate
        }
        
        let contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        if let found = contents.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return found
        }
        
        throw NSError(domain: "CleanMacUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: "CleanMac.app not found in downloaded update archive."])
    }
    
    @MainActor
    private static func replaceAndRelaunch(newAppURL: URL, targetAppURL: URL) throws {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let targetParent = targetAppURL.deletingLastPathComponent().path
        let isWritable = FileManager.default.isWritableFile(atPath: targetParent) &&
                         (!FileManager.default.fileExists(atPath: targetAppURL.path) || FileManager.default.isWritableFile(atPath: targetAppURL.path))
        
        if !isWritable {
            let escapedNew = newAppURL.path.replacingOccurrences(of: "\"", with: "\\\"")
            let escapedTarget = targetAppURL.path.replacingOccurrences(of: "\"", with: "\\\"")
            let appleScriptSource = """
            do shell script "rm -rf \\"\(escapedTarget)\\" && mv -f \\"\(escapedNew)\\" \\"\(escapedTarget)\\" && xattr -cr \\"\(escapedTarget)\\"" with administrator privileges
            """
            if let script = NSAppleScript(source: appleScriptSource) {
                var errorInfo: NSDictionary?
                script.executeAndReturnError(&errorInfo)
                if let err = errorInfo {
                    let message = err[NSAppleScript.errorMessage] as? String ?? "Administrator permission was cancelled."
                    throw NSError(domain: "CleanMacUpdater", code: 4, userInfo: [NSLocalizedDescriptionKey: message])
                }
            }
            
            let relaunchScript = """
            (while kill -0 \(currentPID) 2>/dev/null; do sleep 0.2; done; open "\(targetAppURL.path)") &
            """
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", relaunchScript]
            try task.run()
            NSApp.terminate(nil)
            return
        }
        
        let updaterScript = """
        (
            while kill -0 \(currentPID) 2>/dev/null; do
                sleep 0.2
            done
            rm -rf "\(targetAppURL.path)"
            mv -f "\(newAppURL.path)" "\(targetAppURL.path)"
            xattr -cr "\(targetAppURL.path)"
            open "\(targetAppURL.path)"
        ) >/dev/null 2>&1 &
        """
        
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", updaterScript]
        try task.run()
        
        NSApp.terminate(nil)
    }
}

// MARK: - Atom Feed XML Parser

private final class GitHubAtomParserDelegate: NSObject, XMLParserDelegate {
    var firstEntry: AtomReleaseEntry?
    
    private var insideEntry = false
    private var currentElement = ""
    private var titleBuffer = ""
    private var contentBuffer = ""
    private var linkHref = ""
    
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if firstEntry != nil { return }
        if elementName == "entry" {
            insideEntry = true
            titleBuffer = ""
            contentBuffer = ""
            linkHref = ""
        } else if insideEntry {
            currentElement = elementName
            if elementName == "link", let href = attributeDict["href"], !href.isEmpty {
                linkHref = href
            }
        }
    }
    
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideEntry, firstEntry == nil else { return }
        if currentElement == "title" {
            titleBuffer += string
        } else if currentElement == "content" {
            contentBuffer += string
        }
    }
    
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard insideEntry, firstEntry == nil else { return }
        if elementName == "entry" {
            insideEntry = false
            guard let url = URL(string: linkHref), url.path.contains("/releases/tag/") else {
                return
            }
            let tag = url.lastPathComponent
            let version = GitHubRelease.normalizeVersion(tag)
            guard !version.isEmpty else { return }
            
            let cleanNotes = Self.stripHTML(contentBuffer)
            firstEntry = AtomReleaseEntry(
                tag: tag,
                version: version,
                title: titleBuffer.trimmingCharacters(in: .whitespacesAndNewlines),
                notes: cleanNotes,
                htmlURL: url
            )
            parser.abortParsing()
        } else if elementName == currentElement {
            currentElement = ""
        }
    }
    
    private static func stripHTML(_ html: String) -> String {
        let withNewlines = html
            .replacingOccurrences(of: "</li>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<li[^>]*>", with: "• ", options: .regularExpression)
        let stripped = withNewlines.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let decoded = stripped
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        return decoded
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
