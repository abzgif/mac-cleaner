import SwiftUI

/// Clean, minimal macOS sidebar with the actual CleanMac app logo, streamlined navigation, and live disk meter.
public struct SidebarView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var updater = AppUpdaterViewModel.shared
    
    public init() {}
    
    private var hasAvailableUpdate: Bool {
        if case .updateAvailable = updater.state { return true }
        return false
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            // App Brand Header with Actual App Logo
            HStack(spacing: 10) {
                AppLogoView(size: 34)
                    .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1)
                
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("CleanMac")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.primary)
                        Text("v\(updater.currentVersion)")
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    Text("Safe System Cleaner")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)
            
            List(selection: $appState.selectedTab) {
                ForEach(NavigationTab.primaryTabs) { tab in
                    NavigationLink(value: tab) {
                        HStack(spacing: 10) {
                            Image(systemName: tab.iconName)
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(tab.title)
                                    .font(.system(size: 13, weight: .medium))
                                Text(tab.subtitle)
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if tab == .settings && hasAvailableUpdate {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .listStyle(.sidebar)
            
            // Minimal Neutral Disk Storage Footer
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Image(systemName: "internaldrive")
                            .foregroundColor(.secondary)
                            .font(.system(size: 11))
                        Text("Macintosh HD")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("\(appState.diskUsage.formattedFree) free")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 5)
                            Capsule()
                                .fill(storageBarColor)
                                .frame(width: max(geo.size.width * CGFloat(appState.diskUsage.usedRatio), 6), height: 5)
                        }
                    }
                    .frame(height: 5)
                    
                    HStack {
                        Text("\(appState.diskUsage.formattedUsed) of \(appState.diskUsage.formattedTotal) used")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(Int(appState.diskUsage.usedRatio * 100))%")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }
    
    private var storageBarColor: Color {
        if appState.diskUsage.usedRatio > 0.90 { return .red }
        if appState.diskUsage.usedRatio > 0.80 { return .orange }
        return .primary.opacity(0.75)
    }
}
