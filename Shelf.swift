import AppKit
import UniformTypeIdentifiers
import ImageIO
import Vision

enum ShelfFilter: String, CaseIterable {
    case all = "All", pinned = "Pinned", text = "Text", link = "Links", image = "Images", file = "Files"

    var symbol: String {
        switch self {
        case .all: return "square.stack.3d.up"
        case .pinned: return "pin.fill"
        case .text: return "text.alignleft"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "doc"
        }
    }
}

struct ShelfEntry: Identifiable {
    let id = UUID()
    var clip: Clip
    let kind: ShelfFilter
    let text: String
    let heading: String
    let detail: String

    var canJoin: Bool { kind == .text || kind == .link }

    init(_ clip: Clip) {
        self.clip = clip
        let files = clip.items.compactMap { item -> URL? in
            guard let data = item.representations[NSPasteboard.PasteboardType.fileURL.rawValue],
                  let value = String(data: data, encoding: .utf8) else { return nil }
            return URL(string: value)
        }
        let bytes = ByteCountFormatter.string(fromByteCount: Int64(clip.byteCount), countStyle: .file)
        if !files.isEmpty {
            kind = .file
            heading = files.count == 1 ? files[0].lastPathComponent : "\(files.count) files"
            text = files.map(\.path).joined(separator: "\n")
            detail = "File reference"
        } else if clip.items.contains(where: \.hasImage) {
            kind = .image
            text = ""
            let data = Self.imageData(clip)
            var dimensions = ""
            if let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
               let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
               let w = info[kCGImagePropertyPixelWidth as String] as? Int,
               let h = info[kCGImagePropertyPixelHeight as String] as? Int {
                dimensions = "\(w) × \(h)"
            }
            heading = clip.source == "Screenshot" ? "Screenshot" : "Image"
            detail = dimensions.isEmpty ? bytes : dimensions + "  ·  " + bytes
        } else {
            // Avoid importing remote HTML resources while browsing the shelf.
            let strings = clip.items.compactMap { item -> String? in
                var data = item.representations
                data.removeValue(forKey: NSPasteboard.PasteboardType.html.rawValue)
                return Clip.Item(representations: data).plainText
            }
            text = strings.joined(separator: "\n")
            if strings.isEmpty {
                kind = .file
                heading = clip.title
                detail = bytes
            } else if text.utf8.count < 8192, let url = URL(string: text),
                      ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host {
                kind = .link
                heading = host
                detail = "Link"
            } else {
                kind = .text
                let first = text.prefix(180).split(whereSeparator: \.isNewline).first
                let line = first?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
                heading = line.isEmpty ? clip.title : line
                detail = text.utf8.count > 100_000 ? bytes : "\(text.count.formatted()) characters"
            }
        }
    }

    static func imageData(_ clip: Clip) -> Data? {
        for item in clip.items {
            if let png = item.representations[UTType.png.identifier] { return png }
            if let image = item.representations.first(where: { UTType($0.key)?.conforms(to: .image) == true }) {
                return image.value
            }
        }
        return nil
    }

    private static let thumbnails: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    func thumbnail(size: Int) -> NSImage? {
        if size <= 100, let cached = Self.thumbnails.object(forKey: id as NSUUID) { return cached }
        guard kind == .image, let data = Self.imageData(clip),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: size]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let result = NSImage(cgImage: image, size: .zero)
        if size <= 100 {
            Self.thumbnails.setObject(result, forKey: id as NSUUID, cost: image.width * image.height * 4)
        }
        return result
    }

    func recognizeText() throws -> String {
        guard let data = Self.imageData(clip) else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        try VNImageRequestHandler(data: data, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    func matches(_ filter: ShelfFilter, terms: [String]) -> Bool {
        guard filter == .all || kind == filter || (filter == .pinned && clip.pinned == true) else { return false }
        return terms.allSatisfy { term in
            heading.localizedStandardContains(term) || (clip.source ?? "").localizedStandardContains(term)
                || text.localizedStandardContains(term)
        }
    }
}

final class Shelf: ObservableObject {
    private let history: History
    private var entries: [ShelfEntry]
    @Published private(set) var results: [ShelfEntry] = []
    @Published var query = "" { didSet { update() } }
    @Published var filter = ShelfFilter.all { didSet { update() } }
    @Published var index = 0
    @Published private(set) var searching = false
    private var searchTask: Task<Void, Never>?
    private let largeHistory: Bool
    @Published var queue: [ShelfEntry] = []
    @Published private(set) var reading: UUID?
    @Published private var extracted: [UUID: String] = [:]
    @Published var notice: String?
    @Published var previewing = false
    @Published var draft: String?
    @Published var showingShortcuts = false
    var destination: String?
    var destinationIcon: NSImage?
    var settings: () -> Void = {}
    var canEdit: Bool { !queue.isEmpty || selected?.canJoin == true || imageText != nil }
    var combined: String { queue.map(\.text).joined(separator: "\n") }
    var displayText: String {
        if !queue.isEmpty { return combined }
        return imageText ?? selected?.text ?? ""
    }

    func togglePreview() {
        guard selected != nil || !queue.isEmpty else { return }
        previewing.toggle()
        notice = nil
    }

    func edit() {
        guard canEdit, draft == nil else { return }
        draft = displayText
        notice = nil
    }

    func back() {
        if draft != nil { draft = nil }
        else if previewing { previewing = false }
        else if !query.isEmpty { query = "" }
        else if filter != .all { filter = .all }
        else { dismiss() }
    }

    var imageText: String? { previewing ? selected.flatMap { extracted[$0.id] } : nil }

    func readImage() {
        guard let entry = selected, entry.kind == .image, reading == nil else { return }
        guard queue.isEmpty else { return }
        previewing = true
        if extracted.removeValue(forKey: entry.id) != nil { return }
        notice = nil
        reading = entry.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = try? entry.recognizeText()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reading = nil
                guard self.selected?.id == entry.id else { return }
                if let result, !result.isEmpty {
                    self.extracted[entry.id] = result
                } else {
                    self.notice = result == nil ? "Could not read image" : "No text found"
                }
            }
        }
    }

    var commit: (Clip, [UUID], Bool) -> Void = { _, _, _ in }
    var dismiss: () -> Void = {}
    var options: () -> Void = {}
    var needsAccess = false
    var permissions: () -> Void = {}

    let keyGuide: KeyGuide

    init(history: History, keyGuide: KeyGuide = KeyGuide()) {
        self.keyGuide = keyGuide
        self.history = history
        entries = history.entries
        largeHistory = history.entries.reduce(0) { $0 + $1.text.utf8.count } > 2 * 1024 * 1024
        update()
    }

    var selected: ShelfEntry? { results.indices.contains(index) ? results[index] : nil }

    deinit { searchTask?.cancel() }

    private func update(keeping position: Int = 0) {
        searchTask?.cancel()
        notice = nil
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if terms.isEmpty || !largeHistory {
            let matches = filter == .all && terms.isEmpty ? entries : entries.filter { $0.matches(filter, terms: terms) }
            show(matches, at: position)
            return
        }
        // A full, text-heavy history can exceed a frame budget. A newer query
        // cancels its predecessor before the older results can replace it.
        searching = true
        results = []
        searchTask = Task.detached(priority: .userInitiated) { [weak self, entries, filter] in
            let matches = entries.filter { !Task.isCancelled && $0.matches(filter, terms: terms) }
            await MainActor.run { [weak self] in
                if !Task.isCancelled { self?.show(matches, at: position) }
            }
        }
    }

    private func show(_ matches: [ShelfEntry], at position: Int) {
        results = matches
        if matches.isEmpty && queue.isEmpty { previewing = false }
        index = min(position, max(0, matches.count - 1))
        searching = false
    }

    func move(_ offset: Int) {
        index = max(0, min(results.count - 1, index + offset))
        notice = nil
    }

    func cycle(_ step: Int) {
        let filters = ShelfFilter.allCases
        let current = filters.firstIndex(of: filter) ?? 0
        filter = filters[(current + step + filters.count) % filters.count]
    }

    func pin() {
        guard let entry = selected, let slot = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        guard history.togglePin(entry.clip) else {
            notice = "Pin limit reached. Unpin another item first."
            return
        }
        let old = index
        entries[slot].clip.pinned = entry.clip.pinned == true ? nil : true
        update(keeping: old)
    }

    func delete() {
        guard let entry = selected else { return }
        extracted.removeValue(forKey: entry.id)
        let old = index
        history.remove(entry.clip)
        entries.removeAll { $0.id == entry.id }
        queue.removeAll { $0.id == entry.id }
        update(keeping: old)
    }

    func toggleJoin() {
        guard let entry = selected, entry.canJoin else { return }
        notice = nil
        if let slot = queue.firstIndex(where: { $0.id == entry.id }) {
            queue.remove(at: slot)
        } else {
            queue.append(entry)
        }
    }

    func submit(copyOnly: Bool = false) {
        guard !searching else { return }
        if let reading, reading == selected?.id { return }
        if draft == nil && queue.isEmpty && imageText == nil {
            if let entry = selected { commit(entry.clip, [], copyOnly) }
            return
        }
        guard var clip = Clip(text: draft ?? displayText) else {
            notice = "Enter text up to 20 MB."
            return
        }
        clip.source = "CopyShelf"
        clip.sourceBundleID = Bundle.main.bundleIdentifier
        clip.capturedAt = Date()
        commit(clip, queue.map(\.id), copyOnly)
    }
}
