import SwiftUI

/// Modern, minimal Smart Clean interface combining live storage overview, category selection, and safe cleanup.
public struct SmartScanView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel = SmartScanViewModel()
    @StateObject private var settings = SettingsViewModel()
    
    public init() {}
    
    public var body: some View {
        VStack(spacing: 0) {
            topStorageHeader
            
            Divider()
            
            if viewModel.isScanning {
                scanningProgressView
            } else if viewModel.hasCompletedScan {
                resultsReviewView
            } else {
                categorySelectionView
            }
            
            bottomActionBar
        }
        .sheet(isPresented: $viewModel.showConfirmationSheet) {
            CleanupConfirmationSheet(
                selectedItems: viewModel.scanResult.selectedItems,
                totalBytes: viewModel.scanResult.selectedSize,
                onConfirm: { autoEmpty in
                    viewModel.executeCleanup(
                        userExclusions: Set(settings.userExclusions),
                        autoEmptyTrash: autoEmpty || settings.autoEmptyTrash
                    ) {
                        appState.refreshDiskUsage()
                    }
                },
                onCancel: {
                    viewModel.showConfirmationSheet = false
                }
            )
        }
        .sheet(isPresented: $viewModel.showResultSheet) {
            cleanupCompletedSheet
        }
    }
    
    // MARK: - Top Storage Header
    
    private var topStorageHeader: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("Smart Clean")
                        .font(.system(size: 22, weight: .bold))
                    
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 10))
                        Text("App Data & IDEs Protected")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.green.opacity(0.12)))
                }
                
                Text("Find real temporary files, sandboxed caches, logs, browser caches, and SDK artifacts accurately.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            // Compact Neutral Storage Ring Card
            HStack(spacing: 14) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(appState.diskUsage.formattedFree) Free")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                    Text("\(appState.diskUsage.formattedUsed) / \(appState.diskUsage.formattedTotal)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.08), lineWidth: 5)
                        .frame(width: 40, height: 40)
                    Circle()
                        .trim(from: 0, to: CGFloat(appState.diskUsage.usedRatio))
                        .stroke(
                            appState.diskUsage.usedRatio > 0.85 ? Color.orange : Color.primary.opacity(0.8),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 40, height: 40)
                    Text("\(Int(appState.diskUsage.usedRatio * 100))%")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
    }
    
    // MARK: - Category Selection View
    
    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]
    
    private var categorySelectionView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PermissionBannerView()
                
                HStack {
                    Text("SCAN CATEGORIES")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    let allSelected = viewModel.selectedCategories.count == ScanCategory.smartCleanCategories.count
                    Button(allSelected ? "Reset Defaults" : "Select All") {
                        if allSelected {
                            viewModel.selectedCategories = Set(ScanCategory.smartCleanCategories.filter { $0.isDefaultSmartScan })
                        } else {
                            viewModel.selectedCategories = Set(ScanCategory.smartCleanCategories)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                }
                
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(ScanCategory.smartCleanCategories) { category in
                        let isSelected = viewModel.selectedCategories.contains(category)
                        categoryCard(category: category, isSelected: isSelected)
                    }
                }
            }
            .padding(28)
        }
    }
    
    private func categoryCard(category: ScanCategory, isSelected: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.09) : Color.primary.opacity(0.04))
                    .frame(width: 36, height: 36)
                Image(systemName: category.iconName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(isSelected ? .primary : .secondary)
            }
            
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(category.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    
                    if !category.isDefaultSmartScan {
                        Text("Optional")
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                            .foregroundColor(.secondary)
                    }
                }
                
                Text(category.description)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Spacer(minLength: 4)
            
            Toggle("", isOn: Binding(
                get: { isSelected },
                set: { checked in
                    if checked {
                        viewModel.selectedCategories.insert(category)
                    } else {
                        viewModel.selectedCategories.remove(category)
                    }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(isSelected ? 0.85 : 0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(isSelected ? Color.primary.opacity(0.18) : Color.primary.opacity(0.07), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelected {
                viewModel.selectedCategories.remove(category)
            } else {
                viewModel.selectedCategories.insert(category)
            }
        }
    }
    
    // MARK: - Scanning Progress View
    
    private var scanningProgressView: some View {
        VStack(spacing: 22) {
            Spacer()
            
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 6)
                    .frame(width: 78, height: 78)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.05, viewModel.progress?.progressFraction ?? 0.1)))
                    .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 78, height: 78)
                    .animation(.easeOut(duration: 0.25), value: viewModel.progress?.progressFraction)
                
                Text("\(Int((viewModel.progress?.progressFraction ?? 0) * 100))%")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }
            
            VStack(spacing: 8) {
                Text(viewModel.progress?.statusMessage ?? "Scanning system locations...")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 460)
                
                HStack(spacing: 12) {
                    Text("\(viewModel.progress?.itemsFoundCount ?? 0) items discovered")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    
                    Text("•")
                        .foregroundColor(.secondary.opacity(0.4))
                    
                    Text(ByteFormatter.format(viewModel.progress?.bytesFound ?? 0))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.primary)
                }
            }
            
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // MARK: - Results Review View
    
    private var resultsReviewView: some View {
        ScrollView {
            VStack(spacing: 14) {
                PermissionBannerView()
                
                let orderedCategories = ScanCategory.smartCleanCategories.filter { viewModel.selectedCategories.contains($0) }
                
                if viewModel.scanResult.allItems.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 44))
                            .foregroundColor(.green)
                        Text("Your Mac is Clean")
                            .font(.system(size: 18, weight: .bold))
                        Text("No unneeded caches, temp files, or logs were found in the selected categories.")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 60)
                } else {
                    // Summary Strip
                    HStack(spacing: 16) {
                        HStack(spacing: 6) {
                            Text("Found:")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                            Text(viewModel.scanResult.formattedTotalSize)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                            Text("(\(viewModel.scanResult.allItems.count) items)")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        
                        Spacer()
                        
                        let anyExpanded = !viewModel.expandedCategories.isEmpty
                        Button(anyExpanded ? "Collapse All" : "Expand All") {
                            if anyExpanded {
                                viewModel.expandedCategories.removeAll()
                            } else {
                                viewModel.expandedCategories = Set(orderedCategories.filter { !viewModel.scanResult.items(for: $0).isEmpty })
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                    
                    ForEach(orderedCategories) { category in
                        let items = viewModel.scanResult.items(for: category)
                        let categorySize = viewModel.scanResult.size(for: category)
                        let selectedCategorySize = viewModel.scanResult.selectedSize(for: category)
                        let isExpanded = viewModel.expandedCategories.contains(category)
                        
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Button {
                                    viewModel.toggleExpansion(for: category)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(.secondary)
                                            .frame(width: 14)
                                        
                                        Image(systemName: category.iconName)
                                            .foregroundColor(.primary.opacity(0.8))
                                            .frame(width: 20)
                                        
                                        Text(category.title)
                                            .font(.system(size: 13, weight: .semibold))
                                        
                                        Text("\(items.count)")
                                            .font(.system(size: 11, weight: .medium, design: .rounded))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                
                                Spacer()
                                
                                if !items.isEmpty {
                                    Button(items.allSatisfy { $0.isSelected } ? "Deselect All" : "Select All") {
                                        let allSelected = items.allSatisfy { $0.isSelected }
                                        viewModel.toggleAllItems(in: category, select: !allSelected)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.secondary)
                                }
                                
                                Text(ByteFormatter.format(selectedCategorySize > 0 ? selectedCategorySize : categorySize))
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundColor(selectedCategorySize > 0 ? .primary : .secondary)
                                    .frame(minWidth: 78, alignment: .trailing)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
                            
                            if isExpanded {
                                Divider()
                                if items.isEmpty {
                                    HStack {
                                        Text("No unneeded files found in this category.")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                } else {
                                    LazyVStack(spacing: 0) {
                                        ForEach(items) { item in
                                            FileRowView(item: item) {
                                                viewModel.toggleItemSelection(item)
                                            }
                                            Divider()
                                                .padding(.leading, 40)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.35))
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    }
                }
            }
            .padding(28)
        }
    }
    
    // MARK: - Bottom Action Bar
    
    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14) {
                if viewModel.hasCompletedScan && !viewModel.isScanning {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(viewModel.scanResult.selectedItems.count) items selected to clean")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Text(viewModel.scanResult.formattedSelectedSize)
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundColor(.green)
                    }
                    
                    Spacer()
                    
                    Button("Categories") {
                        viewModel.resetScan()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    
                    Button("Rescan") {
                        viewModel.startScan()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    
                    Button {
                        viewModel.promptReview()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash.fill")
                            Text("Clean Now")
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.green)
                    .disabled(viewModel.scanResult.selectedItems.isEmpty || viewModel.isCleaning)
                } else if viewModel.isScanning {
                    Text("Scanning with physical APFS disk sizing...")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Cancel Scan") {
                        viewModel.cancelScan()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                } else {
                    Text("\(viewModel.selectedCategories.count) of \(ScanCategory.smartCleanCategories.count) categories selected")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    
                    Spacer()
                    
                    Button {
                        viewModel.startScan()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                            Text("Start Smart Scan")
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 16)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(viewModel.selectedCategories.isEmpty)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial)
        }
    }
    
    // MARK: - Cleanup Completed Sheet
    
    private var cleanupCompletedSheet: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 46))
                .foregroundColor(.green)
            
            Text("Cleanup Complete")
                .font(.system(size: 20, weight: .bold))
            
            if let result = viewModel.lastCleanupResult {
                VStack(spacing: 4) {
                    Text(ByteFormatter.format(result.report.bytesFreed))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(.green)
                    Text("\(result.report.fileCount) items cleaned and disk space reclaimed")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                
                if !result.skippedViolations.isEmpty {
                    Text("\(result.skippedViolations.count) protected items were preserved.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                if !result.permissionFailures.isEmpty {
                    Text("\(result.permissionFailures.count) items required additional permissions.")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                }
            }
            
            Button("Done") {
                viewModel.showResultSheet = false
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)
        }
        .padding(32)
        .frame(width: 400)
    }
}
