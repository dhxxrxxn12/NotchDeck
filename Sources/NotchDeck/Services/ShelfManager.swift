import AppKit
import Foundation
import NotchDeckCore
import Observation
import Quartz
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Owns the shelf: drag-in detection helpers, storage, persistence.
///
/// Storage model:
///  - Files/folders already on disk: **reference** (security-scoped bookmark,
///    no copy, doesn't count toward the cap).
///  - Promised files (NSFilePromiseReceiver) and in-memory images: **copied**
///    into Application Support/NotchDeck/Shelf/ (streamed copy, counts toward cap).
///  - Text snippets and links: virtual items stored in the index JSON.
///  - Shelf contents never leave this Mac (no server/LLM involvement).
@MainActor
@Observable
final class ShelfManager: NSObject {
    // MARK: Observable state

    private(set) var items: [ShelfItem] = []
    var thumbnails: [UUID: NSImage] = [:]
    /// True while an external drag hovers the panel (drop-zone highlight).
    var dragHovering = false
    /// Transient user-facing status (cap exceeded, receive progress, ...).
    var statusMessage: String?

    // MARK: Settings (persisted)

    var autoExpandOnDrag: Bool = true {
        didSet { defaults.set(autoExpandOnDrag, forKey: Keys.autoExpandOnDrag) }
    }
    var removeAfterDragOut: Bool = false {
        didSet { defaults.set(removeAfterDragOut, forKey: Keys.removeAfterDragOut) }
    }
    var maxStorageGB: Double = 2.0 {
        didSet { defaults.set(maxStorageGB, forKey: Keys.maxStorageGB) }
    }
    var autoClearDays: Int = 0 {
        didSet { defaults.set(autoClearDays, forKey: Keys.autoClearDays) }
    }

    var capBytes: Int64 { Int64(maxStorageGB * 1_000_000_000) }
    var copiedBytes: Int64 { ShelfLogic.copiedBytes(items) }

    // MARK: Private

    private let defaults: UserDefaults
    private let fileManager = FileManager.default
    private var accessedResources: Set<URL> = []
    private var resolvedCache: [UUID: URL] = [:]
    private var previewItems: [ShelfItem] = []

    private enum Keys {
        static let autoExpandOnDrag = "notchdeck.shelf.autoExpandOnDrag"
        static let removeAfterDragOut = "notchdeck.shelf.removeAfterDragOut"
        static let maxStorageGB = "notchdeck.shelf.maxStorageGB"
        static let autoClearDays = "notchdeck.shelf.autoClearDays"
    }

    // MARK: Paths

    var supportDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("NotchDeck", isDirectory: true)
    }

    var shelfStorageDirectory: URL {
        supportDirectory.appendingPathComponent("Shelf", isDirectory: true)
    }

    private var indexURL: URL {
        supportDirectory.appendingPathComponent("shelf-index.json")
    }

    override init() {
        self.defaults = .standard
        super.init()
        loadSettings()
        try? fileManager.createDirectory(at: shelfStorageDirectory, withIntermediateDirectories: true)
        loadIndex()
        // Resolve everything up-front so missing files are marked immediately.
        for item in items { _ = resolvedURL(for: item) }
        applyAutoClear()
        for item in items where !item.isVirtual { loadThumbnail(for: item) }
        if ProcessInfo.processInfo.environment["NOTCHDECK_DEMO_SHELF"] != nil {
            seedDemoShelfIfNeeded()
        }
    }

    func tearDown() {
        for url in accessedResources { url.stopAccessingSecurityScopedResource() }
        accessedResources.removeAll()
    }

    private func loadSettings() {
        if defaults.object(forKey: Keys.autoExpandOnDrag) != nil { autoExpandOnDrag = defaults.bool(forKey: Keys.autoExpandOnDrag) }
        if defaults.object(forKey: Keys.removeAfterDragOut) != nil { removeAfterDragOut = defaults.bool(forKey: Keys.removeAfterDragOut) }
        if defaults.object(forKey: Keys.maxStorageGB) != nil { maxStorageGB = defaults.double(forKey: Keys.maxStorageGB) }
        if defaults.object(forKey: Keys.autoClearDays) != nil { autoClearDays = defaults.integer(forKey: Keys.autoClearDays) }
    }

    // MARK: - Index persistence

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: indexURL, options: [.atomic])
    }

    private func applyAutoClear() {
        guard autoClearDays > 0 else { return }
        let old = ShelfLogic.itemsOlderThan(days: autoClearDays, now: Date(), items: items)
        for item in old { deleteStoredFile(for: item) }
        if !old.isEmpty {
            let ids = Set(old.map(\.id))
            items.removeAll { ids.contains($0.id) }
            saveIndex()
        }
    }

    // MARK: - Resolution (references, stale bookmarks)

    func resolvedURL(for item: ShelfItem) -> URL? {
        if let cached = resolvedCache[item.id] {
            if fileManager.fileExists(atPath: cached.path) { return cached }
            resolvedCache.removeValue(forKey: item.id)
        }
        var url: URL?
        if let rel = item.storedRelativePath {
            let candidate = shelfStorageDirectory.appendingPathComponent(rel)
            if fileManager.fileExists(atPath: candidate.path) { url = candidate }
        } else if let bookmark = item.bookmarkData {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
               fileManager.fileExists(atPath: resolved.path) {
                url = resolved
            }
        }
        if url == nil, let path = item.sourcePath, fileManager.fileExists(atPath: path) {
            url = URL(fileURLWithPath: path)
        }
        if let url {
            resolvedCache[item.id] = url
            if !accessedResources.contains(url), item.storedRelativePath == nil {
                if url.startAccessingSecurityScopedResource() {
                    accessedResources.insert(url)
                }
            }
        }
        return url
    }

    func isMissing(_ item: ShelfItem) -> Bool {
        ShelfLogic.availability(for: item, hasResolvedURL: resolvedURL(for: item) != nil) == .missing
    }

    // MARK: - Adding items

    func addFiles(_ urls: [URL]) {
        var candidates: [ShelfItem] = []
        for url in urls {
            let name = url.lastPathComponent
            if name.hasPrefix(".") { continue } // skip dotfiles / hidden system items
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            let item = ShelfItem(
                kind: isDir ? .folder : (UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true ? .image : .file),
                displayName: name,
                bookmarkData: bookmark,
                sourcePath: url.path,
                byteSize: byteSize(at: url),
                dedupKey: ShelfLogic.dedupKey(path: url.path)
            )
            candidates.append(item)
        }
        appendNew(candidates)
    }

    func addText(_ strings: [String]) {
        var candidates: [ShelfItem] = []
        for raw in strings {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let capped = String(text.prefix(100_000))
            candidates.append(ShelfItem(
                kind: .text,
                displayName: String(capped.prefix(48)),
                text: capped,
                byteSize: Int64(capped.utf8.count),
                dedupKey: ShelfLogic.dedupKey(text: capped)
            ))
        }
        appendNew(candidates)
    }

    func addURLs(_ urls: [URL]) {
        var candidates: [ShelfItem] = []
        for url in urls {
            let name = url.lastPathComponent.isEmpty ? url.absoluteString : url.lastPathComponent
            candidates.append(ShelfItem(
                kind: .url,
                displayName: name,
                urlString: url.absoluteString,
                byteSize: Int64(url.absoluteString.utf8.count),
                dedupKey: ShelfLogic.dedupKey(urlString: url.absoluteString)
            ))
        }
        appendNew(candidates)
    }

    func addImageData(_ data: Data, suggestedName: String? = nil) {
        guard ShelfLogic.exceedsCap(incomingBytes: Int64(data.count), existing: items, capBytes: capBytes) == false else {
            statusMessage = "Shelf storage limit (\(formattedBytes(capBytes))) reached — item skipped."
            return
        }
        let fileName = "\(UUID().uuidString).png"
        let dest = shelfStorageDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: dest, options: [.atomic])
        } catch {
            statusMessage = "Could not save image to shelf."
            return
        }
        appendNew([ShelfItem(
            kind: .image,
            displayName: suggestedName ?? "Image",
            storedRelativePath: fileName,
            byteSize: Int64(data.count),
            dedupKey: "copied:\(fileName):\(data.count)"
        )])
    }

    private func appendNew(_ candidates: [ShelfItem]) {
        let fresh = ShelfLogic.filterDuplicates(candidates, existing: items)
        guard !fresh.isEmpty else { return }
        items.append(contentsOf: fresh)
        saveIndex()
        for item in fresh {
            _ = resolvedURL(for: item)
            if !item.isVirtual { loadThumbnail(for: item) }
        }
    }

    // MARK: - Drag-in receiving

    /// Accepts a drag pasteboard: promised files first (copied), then file
    /// URLs (referenced), links, images (copied), and text.
    func receiveDrag(from pasteboard: NSPasteboard) async {
        // 1) File promises (Photos/Mail/Safari): receive into storage.
        if let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            await receivePromisedFiles(receivers)
            return
        }

        var fileURLs: [URL] = []
        var webURLs: [URL] = []
        var texts: [String] = []
        var images: [Data] = []

        for item in pasteboard.pasteboardItems ?? [] {
            if let s = item.string(forType: .fileURL), let u = URL(string: s) {
                fileURLs.append(u.standardizedFileURL)
                continue
            }
            if let s = item.string(forType: .URL), let u = URL(string: s) {
                webURLs.append(u)
                continue
            }
            if let d = item.data(forType: .png) ?? item.data(forType: .tiff) {
                images.append(d)
                continue
            }
            if let s = item.string(forType: .string) {
                texts.append(s)
            }
        }

        if !fileURLs.isEmpty { addFiles(fileURLs) }
        if !webURLs.isEmpty { addURLs(webURLs) }
        for data in images { addImageData(data) }
        if !texts.isEmpty { addText(texts) }
    }

    private func receivePromisedFiles(_ receivers: [NSFilePromiseReceiver]) async {
        statusMessage = "Receiving files…"
        let receiveDir = shelfStorageDirectory
            .appendingPathComponent(".receive-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.createDirectory(at: receiveDir, withIntermediateDirectories: true)
        defer {
            statusMessage = nil
            try? fileManager.removeItem(at: receiveDir)
        }

        for receiver in receivers {
            guard let tempURL = await receiveOne(receiver, into: receiveDir) else { continue }
            // Cap check before copying into permanent storage.
            let size = byteSize(at: tempURL)
            if ShelfLogic.exceedsCap(incomingBytes: size, existing: items, capBytes: capBytes) {
                statusMessage = "Shelf storage limit (\(formattedBytes(capBytes))) reached — skipped \(tempURL.lastPathComponent)."
                continue
            }
            let destDir = shelfStorageDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let dest = destDir.appendingPathComponent(tempURL.lastPathComponent)
            do {
                try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)
                try fileManager.copyItem(at: tempURL, to: dest) // streamed by the OS, never loaded in memory
            } catch {
                statusMessage = "Could not store \(tempURL.lastPathComponent)."
                continue
            }
            let isDir = (try? tempURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let rel = dest.path.replacingOccurrences(of: shelfStorageDirectory.path + "/", with: "")
            appendNew([ShelfItem(
                kind: isDir ? .folder : (UTType(filenameExtension: tempURL.pathExtension)?.conforms(to: .image) == true ? .image : .file),
                displayName: tempURL.lastPathComponent,
                storedRelativePath: rel,
                byteSize: size,
                dedupKey: "copied:\(tempURL.lastPathComponent):\(size)"
            )])
        }
    }

    private func receiveOne(_ receiver: NSFilePromiseReceiver, into dir: URL) async -> URL? {
        await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            var resumed = false
            receiver.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: .main) { url, error in
                if resumed { return }
                resumed = true
                cont.resume(returning: error == nil ? url : nil)
            }
        }
    }

    /// Whether a drag pasteboard carries anything we accept (cheap-ish
    /// type scan, called only near the notch during an active drag).
    func dragPasteboardHasAcceptedTypes(_ pasteboard: NSPasteboard) -> Bool {
        let promiseTypes = Set(NSFilePromiseReceiver.readableDraggedTypes)
        for item in pasteboard.pasteboardItems ?? [] {
            let types = Set(item.types.map(\.rawValue))
            if !types.isDisjoint(with: promiseTypes) { return true }
            if item.string(forType: .fileURL) != nil { return true }
            if item.string(forType: .URL) != nil { return true }
            if item.data(forType: .png) != nil || item.data(forType: .tiff) != nil { return true }
            if item.string(forType: .string) != nil { return true }
        }
        return false
    }

    // MARK: - Removal

    func removeItems(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for item in items where ids.contains(item.id) {
            deleteStoredFile(for: item)
            if let url = resolvedCache[item.id], accessedResources.contains(url) {
                url.stopAccessingSecurityScopedResource()
                accessedResources.remove(url)
            }
            resolvedCache.removeValue(forKey: item.id)
            thumbnails.removeValue(forKey: item.id)
        }
        items.removeAll { ids.contains($0.id) }
        saveIndex()
    }

    func clearAll() {
        let all = Set(items.map(\.id))
        removeItems(ids: all)
        // Sweep any orphaned copied files.
        if let contents = try? fileManager.contentsOfDirectory(at: shelfStorageDirectory, includingPropertiesForKeys: nil) {
            for entry in contents where entry.lastPathComponent != ".receive" {
                try? fileManager.removeItem(at: entry)
            }
        }
        statusMessage = "Shelf cleared."
    }

    private func deleteStoredFile(for item: ShelfItem) {
        guard let rel = item.storedRelativePath else { return }
        let url = shelfStorageDirectory.appendingPathComponent(rel)
        // rel may be "uuid/file" (promised) or a bare filename (images).
        try? fileManager.removeItem(at: url)
        if url.deletingLastPathComponent() != shelfStorageDirectory {
            try? fileManager.removeItem(at: url.deletingLastPathComponent())
        }
    }

    // MARK: - Actions

    func copyItems(_ targets: [ShelfItem]) {
        var objects: [NSPasteboardWriting] = []
        for item in targets {
            if let url = resolvedURL(for: item), !isMissing(item) {
                objects.append(url as NSURL)
            } else if item.kind == .text, let text = item.text {
                objects.append(text as NSString)
            } else if item.kind == .url, let s = item.urlString, let u = URL(string: s) {
                objects.append(u as NSURL)
            }
        }
        guard !objects.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(objects)
    }

    func reveal(_ item: ShelfItem) {
        guard let url = resolvedURL(for: item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func open(_ item: ShelfItem) {
        if item.kind == .url, let s = item.urlString, let u = URL(string: s) {
            NSWorkspace.shared.open(u)
        } else if let url = resolvedURL(for: item) {
            NSWorkspace.shared.open(url)
        }
    }

    func airDrop(_ targets: [ShelfItem]) {
        let urls = targets.filter { !isMissing($0) }.compactMap { resolvedURL(for: $0) }
        guard !urls.isEmpty else {
            statusMessage = "No files available for AirDrop."
            return
        }
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            statusMessage = "AirDrop unavailable on this Mac."
            return
        }
        service.perform(withItems: urls)
    }

    // MARK: - Drag out

    /// Builds NSDraggingItems for dragging the given items out (files as
    /// file URLs — references open in place, copies from storage; text and
    /// links as strings/URLs). Removal after a successful drop-out is
    /// handled by the tile's drag-session callback in ShelfView.
    func dragItems(for targets: [ShelfItem]) -> [NSDraggingItem] {
        var result: [NSDraggingItem] = []
        for item in targets {
            if let url = resolvedURL(for: item), !isMissing(item) {
                result.append(NSDraggingItem(pasteboardWriter: url as NSURL))
            } else if item.kind == .text, let text = item.text {
                result.append(NSDraggingItem(pasteboardWriter: text as NSString))
            } else if item.kind == .url, let s = item.urlString, let u = URL(string: s) {
                result.append(NSDraggingItem(pasteboardWriter: u as NSURL))
            }
        }
        return result
    }

    // MARK: - Quick Look

    func quickLook(_ targets: [ShelfItem]) {
        previewItems = targets.filter { resolvedURL(for: $0) != nil }
        guard !previewItems.isEmpty else { return }
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    // MARK: - Thumbnails

    func loadThumbnail(for item: ShelfItem) {
        guard thumbnails[item.id] == nil else { return }
        guard let url = resolvedURL(for: item) else { return }
        // Synchronous generic icon first (instant), then async QuickLook art.
        thumbnails[item.id] = NSWorkspace.shared.icon(forFile: url.path)
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: NSSize(width: 80, height: 80),
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .all
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let rep else { return }
            let image = NSImage(cgImage: rep.cgImage, size: NSSize(width: 80, height: 80))
            DispatchQueue.main.async { self?.thumbnails[item.id] = image }
        }
    }

    func fallbackIcon(for item: ShelfItem) -> NSImage {
        if let thumb = thumbnails[item.id] { return thumb }
        if let url = resolvedURL(for: item) { return NSWorkspace.shared.icon(forFile: url.path) }
        switch item.kind {
        case .text: return NSWorkspace.shared.icon(for: .plainText)
        case .url: return NSWorkspace.shared.icon(for: .url)
        case .folder: return NSWorkspace.shared.icon(for: .folder)
        default: return NSWorkspace.shared.icon(forFileType: "public.data")
        }
    }

    // MARK: - Helpers

    func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func byteSize(at url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey, .isDirectoryKey]
        guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        if vals.isDirectory == true {
            var total: Int64 = 0
            var count = 0
            if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let fileURL as URL in enumerator {
                    count += 1
                    if count > 5000 { break }
                    if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        total += Int64(size)
                    }
                }
            }
            return total
        }
        return Int64(vals.fileSize ?? 0)
    }

    /// Debug aid: NOTCHDECK_DEMO_SHELF=1 seeds a few demo items.
    private func seedDemoShelfIfNeeded() {
        let dir = URL(fileURLWithPath: "/tmp/NotchDeckDemo", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let textFile = dir.appendingPathComponent("Demo Notes.txt")
        if !fileManager.fileExists(atPath: textFile.path) {
            try? "Shelf demo document\nDragged files land here as references.".write(to: textFile, atomically: true, encoding: .utf8)
        }
        let imgFile = dir.appendingPathComponent("Demo Photo.png")
        if !fileManager.fileExists(atPath: imgFile.path), let img = NSImage(systemSymbolName: "photo", accessibilityDescription: nil) {
            let tiff = img.tiffRepresentation ?? Data()
            try? tiff.write(to: imgFile)
        }
        addFiles([textFile, imgFile])
        addText(["Demo text snippet from the shelf"])
        addURLs([URL(string: "https://www.apple.com")!])
    }
}

// MARK: - Quick Look data source

extension ShelfManager: QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewItems.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard previewItems.indices.contains(index),
              let url = resolvedURL(for: previewItems[index]) else { return nil }
        return url as NSURL
    }
}
