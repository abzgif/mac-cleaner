import SwiftUI
import AppKit

/// Clean, filter-free interface for selecting single or multiple macOS applications to uninstall
/// along with ALL associated Group Containers, Containers, Application Support, Caches, HTTPStorages,
/// WebKit, Preferences, Logs, Saved States, and LaunchAgents.
public struct AppUninstallerView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel = AppUninstallerViewModel()
    @StateObject private var settings = SettingsViewModel()
    
    public init() {}
    
    private var totalInstalledFootprint: Int64 {
        viewModel.userApps.reduce(0) { $0 + $1.totalSize }
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            // Clean Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Applications")
                            .font(.system(size: 22, weight: .bold))
                        if !viewModel.userApps.isEmpty {
                            Text("\(viewModel.userApps.count) apps • \(ByteFormatter.format(totalInstalledFootprint))")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                    }
                    Text("Inspect true app footprints including Group Containers, Containers, Caches, and Support files.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Button {
                    viewModel.scan()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isScanning)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
            
            Divider()
            
            // Status Banner
            if let status = viewModel.statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text(status)
                        .font(.system(size: 12))
                    Spacer()
                    Button {
                        viewModel.statusMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.1))
                
                Divider()
            }
            
            if viewModel.isScanning {
                VStack(spacing: 14) {
                    Spacer()
                    ProgressView()
                        .scaleEffect(1.2)
                    Text("Measuring applications & Group Containers...")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.userApps.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("No Applications Loaded")
                        .font(.headline)
                    Button("Scan Applications") {
                        viewModel.scan()
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    leftAppListPane
                    rightDetailPane
                }
            }
        }
        .onAppear {
            if viewModel.apps.isEmpty {
                viewModel.scan()
            }
        }
        .confirmationDialog(
            uninstallDialogTitle,
            isPresented: $viewModel.showConfirmation,
            titleVisibility: .visible
        ) {
            Button(uninstallConfirmButtonTitle, role: .destructive) {
                viewModel.executeUninstall(
                    userExclusions: Set(settings.userExclusions),
                    autoEmptyTrash: settings.autoEmptyTrash
                )
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Selected application bundles and all checked support, Group Container, cache, and preference files (\(ByteFormatter.format(viewModel.totalUninstallSize))) will be moved safely to macOS Trash.")
        }
    }
    
    private var uninstallDialogTitle: String {
        let targets = viewModel.appsToUninstall
        if targets.count == 1, let first = targets.first {
            return "Uninstall \(first.name)?"
        }
        return "Uninstall \(targets.count) Selected Applications?"
    }
    
    private var uninstallConfirmButtonTitle: String {
        let targets = viewModel.appsToUninstall
        if targets.count <= 1 {
            return "Uninstall & Clean Files"
        }
        return "Uninstall \(targets.count) Apps & Clean Files"
    }
    
    // MARK: - Left Column: Multi-Select Application List
    
    private var leftAppListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.system(size: 12))
                TextField("Search applications...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)
            
            HStack {
                if !viewModel.checkedApps.isEmpty {
                    Text("\(viewModel.checkedApps.count) selected")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary)
                } else {
                    Text("\(viewModel.filteredApps.count) applications")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                if !viewModel.filteredApps.isEmpty {
                    let allSelected = viewModel.filteredApps.allSatisfy { $0.isSelected }
                    Button(allSelected ? "Deselect All" : "Select All") {
                        viewModel.selectAllFiltered(!allSelected)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            
            Divider()
            
            if viewModel.filteredApps.isEmpty {
                VStack {
                    Spacer()
                    Text("No matching applications")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                }
            } else {
                List(selection: $viewModel.selectedAppId) {
                    ForEach(viewModel.filteredApps) { app in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { app.isSelected },
                                set: { _ in viewModel.toggleAppSelection(app) }
                            ))
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                            
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundleURL.path))
                                .resizable()
                                .frame(width: 28, height: 28)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                Text("\(app.relatedItems.count + 1) items")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                            
                            Text(app.formattedTotalSize)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(app.isSelected ? .primary : .secondary)
                        }
                        .padding(.vertical, 3)
                        .tag(app.id)
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 270, idealWidth: 300, maxWidth: 350)
    }
    
    // MARK: - Right Column: Selected App(s) Details & Batch Action Footer
    
    private var rightDetailPane: some View {
        VStack(spacing: 0) {
            if let selected = viewModel.selectedApp {
                AppDetailInspectorView(app: selected, viewModel: viewModel)
            } else {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "macwindow")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary.opacity(0.4))
                    Text("Select an application to inspect its files")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 460)
    }
}

private struct AppDetailInspectorView: View {
    let app: AppItem
    @ObservedObject var viewModel: AppUninstallerViewModel
    
    private var hasLockedRelatedFiles: Bool {
        app.relatedItems.contains { $0.accessError != nil }
    }
    
    private var isAppRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            ($0.bundleIdentifier != nil && $0.bundleIdentifier == app.bundleIdentifier) ||
            $0.bundleURL == app.bundleURL
        }
    }
    
    private var groupedRelatedFiles: [(title: String, items: [ScannedItem])] {
        var groups: [(String, [ScannedItem])] = []
        let groupContainers = app.relatedItems.filter { $0.path.contains("/Group Containers/") }
        let containers = app.relatedItems.filter { $0.path.contains("/Containers/") && !$0.path.contains("/Group Containers/") }
        let support = app.supportItems
        let caches = app.relatedItems.filter {
            $0.path.contains("/Caches/") || $0.path.contains("/HTTPStorages/") || $0.path.contains("/WebKit/")
        }
        let prefsAndAgents = app.relatedItems.filter {
            $0.path.contains("/Preferences/") || $0.path.contains("/LaunchAgents/") || $0.path.contains("/Cookies/")
        }
        let logsAndState = app.relatedItems.filter {
            $0.path.contains("/Logs/") || $0.path.contains("/Saved Application State/") || $0.path.contains("/Application Scripts/")
        }
        
        let accountedIDs = Set(
            (groupContainers + containers + support + caches + prefsAndAgents + logsAndState).map(\.id)
        )
        let other = app.relatedItems.filter { !accountedIDs.contains($0.id) }
        
        if !groupContainers.isEmpty { groups.append(("Group Containers", groupContainers)) }
        if !containers.isEmpty { groups.append(("App Containers", containers)) }
        if !support.isEmpty { groups.append(("Application Support", support)) }
        if !caches.isEmpty { groups.append(("Caches, HTTP & WebKit", caches)) }
        if !prefsAndAgents.isEmpty { groups.append(("Preferences & Launch Agents", prefsAndAgents)) }
        if !logsAndState.isEmpty { groups.append(("Logs, Scripts & Saved State", logsAndState)) }
        if !other.isEmpty { groups.append(("Other Files", other)) }
        return groups
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Multi-App Batch Banner
            if viewModel.checkedApps.count > 1 {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.primary)
                    Text("\(viewModel.checkedApps.count) applications checked for batch uninstall")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button("Clear Selection") {
                        viewModel.selectAllFiltered(false)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.05))
                
                Divider()
            }
            
            // Focused App Summary Header
            HStack(spacing: 16) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundleURL.path))
                    .resizable()
                    .frame(width: 52, height: 52)
                
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(app.name)
                            .font(.system(size: 17, weight: .bold))
                        if isAppRunning {
                            Text("Running")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.green.opacity(0.14)))
                                .foregroundColor(.green)
                        }
                    }
                    if let bID = app.bundleIdentifier {
                        Text(bID)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    Text(app.bundleURL.path)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                
                Spacer()
                
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Total Footprint")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text(app.formattedTotalSize)
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                }
            }
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
            
            Divider()
            
            // Scrollable Grouped File Breakdown
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if hasLockedRelatedFiles {
                        HStack(spacing: 10) {
                            Image(systemName: "lock.shield")
                                .foregroundColor(.orange)
                            Text("Some sandboxed containers are restricted by macOS. Grant Full Disk Access in System Settings to measure their full size.")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Grant Access") {
                                PermissionHelper.openFullDiskAccessSettings()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.2), lineWidth: 1))
                    }
                    
                    if viewModel.checkedApps.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SELECTED APPLICATIONS (\(viewModel.checkedApps.count))")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.secondary)
                            
                            VStack(spacing: 6) {
                                ForEach(viewModel.checkedApps) { checkedApp in
                                    HStack(spacing: 10) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: checkedApp.bundleURL.path))
                                            .resizable()
                                            .frame(width: 22, height: 22)
                                        Text(checkedApp.name)
                                            .font(.system(size: 12, weight: .medium))
                                        Text("(\(checkedApp.relatedItems.filter { $0.isSelected }.count) support files)")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                        Spacer()
                                        Text(checkedApp.formattedTotalSize)
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        Button {
                                            viewModel.toggleAppSelection(checkedApp)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundColor(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                                    )
                                }
                            }
                        }
                    }
                    
                    // Main App Bundle Row
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("APPLICATION BUNDLE")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(app.formattedAppSize)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.square.fill")
                                .foregroundColor(.accentColor)
                            Image(systemName: "app.fill")
                                .foregroundColor(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.bundleURL.lastPathComponent)
                                    .font(.system(size: 13, weight: .medium))
                                Text(app.bundleURL.path)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(app.formattedAppSize)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundColor(.primary.opacity(0.85))
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                        )
                    }
                    
                    // Grouped Associated Files
                    if !groupedRelatedFiles.isEmpty {
                        ForEach(groupedRelatedFiles, id: \.title) { group in
                            let groupTotal = group.items.reduce(0) { $0 + $1.size }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(group.title.uppercased()) (\(group.items.count))")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Text(ByteFormatter.format(groupTotal))
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                
                                VStack(spacing: 0) {
                                    ForEach(group.items) { item in
                                        FileRowView(item: item) {
                                            viewModel.toggleRelatedFile(in: app, itemId: item.id)
                                        }
                                        if item.id != group.items.last?.id {
                                            Divider()
                                                .padding(.leading, 36)
                                        }
                                    }
                                }
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.45))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                                )
                            }
                        }
                    } else {
                        Text("No additional support, container, or preference files detected for \(app.name).")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .padding(.top, 4)
                    }
                }
                .padding(20)
            }
            
            Divider()
            
            // Bottom Action Bar
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    let count = viewModel.appsToUninstall.count
                    Text("\(count) app\(count == 1 ? "" : "s") (\(viewModel.totalUninstallItemCount) items) selected")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text(ByteFormatter.format(viewModel.totalUninstallSize))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundColor(.red)
                }
                
                Spacer()
                
                Button {
                    viewModel.promptUninstall()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash.fill")
                        if viewModel.appsToUninstall.count > 1 {
                            Text("Uninstall \(viewModel.appsToUninstall.count) Apps & Clean")
                                .fontWeight(.semibold)
                        } else {
                            Text("Uninstall & Clean")
                                .fontWeight(.semibold)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.red)
                .disabled(viewModel.appsToUninstall.isEmpty || viewModel.isUninstalling)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial)
        }
    }
}
