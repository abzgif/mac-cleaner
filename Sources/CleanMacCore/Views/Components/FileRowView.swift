import SwiftUI
import AppKit

/// Displays an individual file or directory item with selection toggle, accurate size (or permission lock badge), and Finder integration.
public struct FileRowView: View {
    public let item: ScannedItem
    public let onToggle: () -> Void
    
    public init(item: ScannedItem, onToggle: @escaping () -> Void) {
        self.item = item
        self.onToggle = onToggle
    }
    
    private var isPermissionLocked: Bool {
        item.accessError != nil && item.size == 0
    }
    
    public var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { item.isSelected },
                set: { _ in onToggle() }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            
            Image(systemName: isPermissionLocked ? "lock.fill" : item.category.iconName)
                .foregroundColor(isPermissionLocked ? .orange : (item.riskWarning != nil ? .orange : .secondary))
                .frame(width: 18)
            
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    
                    if let warning = item.riskWarning {
                        Text(warning)
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.orange.opacity(0.14)))
                            .foregroundColor(.orange)
                    }
                    
                    if let error = item.accessError {
                        Text(error)
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                            .foregroundColor(.orange)
                    }
                }
                
                Text(item.path)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            
            Spacer()
            
            if isPermissionLocked {
                Text("Locked")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.orange)
            } else {
                Text(item.formattedSize)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(item.size > 0 ? .primary.opacity(0.85) : .secondary)
            }
            
            Button {
                QuickLookHelper.shared.preview(fileURL: item.url)
            } label: {
                Image(systemName: "eye")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Quick Look Preview")
            
            Button {
                NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Reveal in Finder")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(item.isSelected ? Color.primary.opacity(0.04) : Color.clear)
        )
    }
}
