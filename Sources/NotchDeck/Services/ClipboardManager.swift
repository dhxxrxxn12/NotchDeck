import AppKit
import Foundation
import NotchDeckCore
import Observation

/// Clipboard history: polls `NSPasteboard.general.changeCount` once per
/// second ONLY while enabled (panel expanded on the Clipboard tab),
/// stores the last 30 text/link/image items, and never stores
/// concealed/transient content (password managers).
@MainActor
@Observable
final class ClipboardManager {
    private(set) var items: [ClipboardEntry] = []
    var searchText = ""

    private let fileManager = FileManager.default
    private var pollTask: Task<Void, Never>?
    private var lastChangeCount = 0
    private(set) var pollingEnabled = false

    private var supportDirectory: URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchDeck/Clipboard", isDirectory: true)
    }
    private var indexURL: URL {
        supportDirectory.appendingPathComponent("index.json")
    }

    init() {
        try? fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        loadIndex()
        lastChangeCount = NSPasteboard.general.changeCount
    }

    func tearDown() {
        setPollingEnabled(false)
    }

    // MARK: - Polling

    func setPollingEnabled(_ enabled: Bool) {
        guard enabled != pollingEnabled else { return }
        pollingEnabled = enabled
        if enabled {
            lastChangeCount = NSPasteboard.general.changeCount
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self, !Task.isCancelled else { break }
                    self.checkPasteboard()
                }
            }
        } else {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    private func checkPasteboard() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        let typeNames = pasteboard.types?.map(\.rawValue) ?? []
        if ClipboardLogic.shouldSkip(types: typeNames) { return }

        // URL first (specific), then text, then image data.
        if let urlString = pasteboard.string(forType: .URL), URL(string: urlString) != nil {
            insert(ClipboardEntry(kind: .url, urlString: urlString))
            return
        }
        if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            insert(ClipboardEntry(kind: .text, text: String(text.prefix(100_000))))
            return
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            let filename = "\(UUID().uuidString).png"
            let dest = supportDirectory.appendingPathComponent(filename)
            if let image = NSImage(data: data), let tiff = image.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiff),
               let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: dest, options: [.atomic])
                insert(ClipboardEntry(kind: .image, imageFilename: filename))
            }
        }
    }

    private func insert(_ entry: ClipboardEntry) {
        // Skip echoing the item we just wrote ourselves (copy-back).
        items = ClipboardLogic.inserting(entry, into: items)
        saveIndex()
    }

    // MARK: - Actions

    func copy(_ entry: ClipboardEntry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch entry.kind {
        case .text:
            if let text = entry.text { pasteboard.setString(text, forType: .string) }
        case .url:
            if let s = entry.urlString, let url = URL(string: s) {
                pasteboard.writeObjects([url as NSURL])
            }
        case .image:
            if let url = imageURL(for: entry), let image = NSImage(contentsOf: url) {
                pasteboard.writeObjects([image])
            }
        }
        lastChangeCount = pasteboard.changeCount // don't re-ingest our own write
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        saveIndex()
    }

    func delete(id: UUID) {
        if let entry = items.first(where: { $0.id == id }), let filename = entry.imageFilename {
            try? fileManager.removeItem(at: supportDirectory.appendingPathComponent(filename))
        }
        items.removeAll { $0.id == id }
        saveIndex()
    }

    func imageURL(for entry: ClipboardEntry) -> URL? {
        guard let filename = entry.imageFilename else { return nil }
        let url = supportDirectory.appendingPathComponent(filename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    var filteredItems: [ClipboardEntry] {
        guard !searchText.isEmpty else { return items }
        let q = searchText.lowercased()
        return items.filter {
            ($0.text?.lowercased() ?? "").contains(q)
                || ($0.urlString?.lowercased() ?? "").contains(q)
                || $0.displayTitle.lowercased().contains(q)
        }
    }

    // MARK: - Persistence

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([ClipboardEntry].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }
}
