import AppKit
import NotchDeckCore
import SwiftUI

/// Clipboard tab: searchable history (latest first). Click copies back
/// to the pasteboard; pin keeps an item past the 30-entry cap.
struct ClipboardView: View {
    @Bindable var clipboard: ClipboardManager
    var liquidGlassEnabled: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.white.opacity(0.5))
                TextField("Search clipboard history…", text: $clipboard.searchText)
                    .textFieldStyle(.plain)
                    .foregroundStyle(.white)
                    .font(.system(size: 12))
                if !clipboard.searchText.isEmpty {
                    Button { clipboard.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .notchGlass(cornerRadius: 10, enabled: liquidGlassEnabled)

            if clipboard.items.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .foregroundStyle(Color.white.opacity(0.55))
                    Text("Copy something and it will appear here (password-manager items are never recorded).")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .padding(.top, 4)
            } else if clipboard.filteredItems.isEmpty {
                Text("No matches for “\(clipboard.searchText)”")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .padding(.top, 4)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(clipboard.filteredItems) { entry in
                            row(for: entry)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(for entry: ClipboardEntry) -> some View {
        HStack(spacing: 9) {
            kindIcon(entry)
                .frame(width: 22)
            Button { clipboard.copy(entry) } label: {
                Text(entry.displayTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy to clipboard")
            Text(entry.dateAdded, style: .time)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.45))
            Button { clipboard.togglePin(id: entry.id) } label: {
                Image(systemName: entry.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(entry.isPinned ? Color.yellow : Color.white.opacity(0.55))
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .help(entry.isPinned ? "Unpin" : "Pin (keeps past the 30-item cap)")
            Button { clipboard.delete(id: entry.id) } label: {
                Image(systemName: "trash")
                    .foregroundStyle(Color.white.opacity(0.55))
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .help("Delete")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .notchGlass(cornerRadius: 10, interactive: true, enabled: liquidGlassEnabled)
    }

    @ViewBuilder
    private func kindIcon(_ entry: ClipboardEntry) -> some View {
        switch entry.kind {
        case .text:
            Image(systemName: "text.alignleft")
                .foregroundStyle(Color.white.opacity(0.7))
                .font(.system(size: 12))
        case .url:
            Image(systemName: "link")
                .foregroundStyle(Color.cyan)
                .font(.system(size: 12))
        case .image:
            if let url = clipboard.imageURL(for: entry), let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(Color.purple)
                    .font(.system(size: 12))
            }
        }
    }
}
