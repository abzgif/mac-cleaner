import SwiftUI
import AppKit

/// Renders the actual CleanMac application icon from the app bundle (`AppIcon.png` / `AppIcon.icns`)
/// or `NSApp.applicationIconImage`, with crisp high-DPI scaling.
public struct AppLogoView: View {
    public let size: CGFloat
    
    public init(size: CGFloat = 32) {
        self.size = size
    }
    
    public var body: some View {
        Group {
            if let nsImage = Self.loadAppIcon() {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            }
        }
        .accessibilityLabel("CleanMac Logo")
    }
    
    private static func loadAppIcon() -> NSImage? {
        // 1. Bundled high-res PNG inside CleanMac.app/Contents/Resources/AppIcon.png
        if let pngURL = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let image = NSImage(contentsOf: pngURL) {
            return image
        }
        
        // 2. Bundled macOS ICNS inside CleanMac.app/Contents/Resources/AppIcon.icns
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: icnsURL) {
            return image
        }
        
        // 3. Bundle image lookup by name
        if let named = Bundle.main.image(forResource: NSImage.Name("AppIcon")) {
            return named
        }
        
        // 4. Development fallback when running directly via `swift run` from repo root
        let devPaths = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/AppIcon_1024.png"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/AppIcon.icns")
        ]
        for url in devPaths {
            if FileManager.default.fileExists(atPath: url.path),
               let image = NSImage(contentsOf: url) {
                return image
            }
        }
        
        // 5. System-provided application icon
        return NSApp.applicationIconImage
    }
}
