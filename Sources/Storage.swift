import AppKit
import ImageIO
import UniformTypeIdentifiers

struct PagePhoto: Codable, Equatable {
    let id: UUID
    let png: Data
    var frame: CGRect

    static func imageData(from source: CGImageSource) -> (png: Data, size: CGSize)? {
        guard CGImageSourceGetType(source).map({ UTType($0 as String)?.conforms(to: .image) == true }) == true,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { return nil }
        // Re-encode pixels only; do not keep the source path, EXIF or GPS metadata.
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { return nil }
        return (bytes as Data, CGSize(width: image.width, height: image.height))
    }

    static func initialFrame(for pixels: CGSize, in area: CGRect, page: CGRect) -> CGRect {
        let targetWidth = min(page.width * 0.62, area.width * 0.82)
        let targetHeight = min(page.height * 0.42, area.height * 0.82)
        let scale = min(targetWidth / pixels.width, targetHeight / pixels.height)
        let size = CGSize(width: pixels.width * scale, height: pixels.height * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    static func adjusted(_ frame: CGRect, by delta: CGPoint, resizing: Bool, within page: CGRect) -> CGRect {
        if !resizing {
            let x = min(page.maxX - frame.width, max(page.minX, frame.minX + delta.x))
            let y = min(page.maxY - frame.height, max(page.minY, frame.minY + delta.y))
            return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
        }
        let w = frame.width, h = frame.height
        let ratio = 1 + (delta.x * w + delta.y * h) / (w * w + h * h)
        let maxScale = min((page.maxX - frame.minX) / w, (page.maxY - frame.minY) / h)
        let minScale = min(1, 24 / max(w, h))
        let scale = min(maxScale, max(minScale, ratio))
        return CGRect(origin: frame.origin, size: CGSize(width: w * scale, height: h * scale))
    }

    var isValid: Bool {
        [frame.origin.x, frame.origin.y, frame.width, frame.height].allSatisfy { $0.isFinite }
            && frame.width > 0 && frame.height > 0 && !png.isEmpty
    }
}

struct Sheet: Codable, Equatable {
    var id = UUID()
    var template: PaperStyle?
    var name: String?

    func title(at index: Int) -> String { name ?? "Лист \(index + 1)" }

    mutating func rename(to proposed: String) {
        let cleaned = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        name = cleaned.isEmpty ? nil : cleaned
    }
}

struct Notebook: Codable, Equatable {
    var name: String
    var template: PaperStyle?
    var sheets = [Sheet()]
    var archivedSheets: [Sheet]?
    var documentID: UUID?
    var packageURL: URL?
    var bookmark: Data?

    var style: PaperStyle { template ?? sheets.first?.template ?? .grid }

    func pageURL(_ sheet: Sheet) throws -> URL {
        guard let packageURL else { throw CocoaError(.fileNoSuchFile) }
        return NotebookStorage.pageURL(sheet, in: packageURL)
    }
}

enum NotebookStorage {
    static let version = 1
    static let files = FileManager.default
    static let suffix = "handnotes"
    private static let manifestName = "Notebook.plist"
    private static let pagesName = "Pages"

    private struct Manifest: Codable, Equatable {
        var version: Int
        var notebook: Notebook
    }

    private struct Page: Codable {
        var version: Int
        var strokes: [PackedStroke]
    }

    // IEEE-754 binary64 triples, little endian. Preserve coordinates and pressure exactly.
    private struct PackedStroke: Codable {
        var points: Data
        var usesPressure: Bool
        var ink: InkSettings?

        init(_ stroke: Stroke) {
            points = Data()
            points.reserveCapacity(24 * stroke.samples.count)
            usesPressure = stroke.usesPressure
            ink = stroke.ink
            for sample in stroke.samples {
                for value in [sample.point.x, sample.point.y, sample.pressure] {
                    var bits = Double(value).bitPattern.littleEndian
                    withUnsafeBytes(of: &bits) { points.append(contentsOf: $0) }
                }
            }
        }

        func unpack() throws -> Stroke {
            guard points.count.isMultiple(of: 24) else { throw CocoaError(.fileReadCorruptFile) }
            let samples = try points.withUnsafeBytes { bytes in
                try stride(from: 0, to: bytes.count, by: 24).map { offset -> Sample in
                    func value(_ delta: Int) -> CGFloat {
                        let bits = bytes.loadUnaligned(fromByteOffset: offset + delta, as: UInt64.self)
                        return CGFloat(Double(bitPattern: UInt64(littleEndian: bits)))
                    }
                    let x = value(0), y = value(8), pressure = value(16)
                    guard x.isFinite, y.isFinite, pressure.isFinite else { throw CocoaError(.fileReadCorruptFile) }
                    return Sample(point: CGPoint(x: x, y: y), pressure: pressure)
                }
            }
            if let ink, !ink.thickness.isFinite { throw CocoaError(.fileReadCorruptFile) }
            return Stroke(samples: samples, usesPressure: usesPressure, ink: ink)
        }
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(value)
    }

    static func pageURL(_ sheet: Sheet, in package: URL) -> URL {
        package.appendingPathComponent(pagesName, isDirectory: true)
            .appendingPathComponent(sheet.id.uuidString + ".ink")
    }

    private static func validate(_ url: URL, directory: Bool) throws {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
        guard values.isSymbolicLink != true,
              directory ? values.isDirectory == true : values.isRegularFile == true else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func readPage(at url: URL) throws -> [Stroke] {
        try validate(url.deletingLastPathComponent().deletingLastPathComponent(), directory: true)
        try validate(url.deletingLastPathComponent(), directory: true)
        try validate(url, directory: false)
        let page = try PropertyListDecoder().decode(Page.self, from: Data(contentsOf: url))
        guard page.version == version else { throw CocoaError(.fileReadUnknown) }
        return try page.strokes.map { try $0.unpack() }
    }

    static func writePage(_ strokes: [Stroke], at url: URL) throws {
        try validate(url.deletingLastPathComponent().deletingLastPathComponent(), directory: true)
        try validate(url.deletingLastPathComponent(), directory: true)
        if files.fileExists(atPath: url.path) { try validate(url, directory: false) }
        try encode(Page(version: version, strokes: strokes.map(PackedStroke.init))).write(to: url, options: .atomic)
    }

    private static func photoURL(for page: URL) -> URL {
        page.deletingPathExtension().appendingPathExtension("photos")
    }

    static func readPhotos(at page: URL) throws -> [PagePhoto] {
        let url = photoURL(for: page)
        guard files.fileExists(atPath: url.path) else { return [] }
        try validate(url.deletingLastPathComponent().deletingLastPathComponent(), directory: true)
        try validate(url.deletingLastPathComponent(), directory: true)
        try validate(url, directory: false)
        let photos = try PropertyListDecoder().decode([PagePhoto].self, from: Data(contentsOf: url))
        guard photos.allSatisfy({ $0.isValid }), Set(photos.map { $0.id }).count == photos.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return photos
    }

    static func writePhotos(_ photos: [PagePhoto], at page: URL) throws {
        let url = photoURL(for: page)
        try validate(url.deletingLastPathComponent().deletingLastPathComponent(), directory: true)
        try validate(url.deletingLastPathComponent(), directory: true)
        try validate(page, directory: false)
        if files.fileExists(atPath: url.path) { try validate(url, directory: false) }
        try encode(photos).write(to: url, options: .atomic)
    }

    private static func readManifest(at package: URL) throws -> Manifest {
        try validate(package, directory: true)
        try validate(package.appendingPathComponent(pagesName, isDirectory: true), directory: true)
        let url = package.appendingPathComponent(manifestName)
        try validate(url, directory: false)
        let manifest = try PropertyListDecoder().decode(Manifest.self, from: Data(contentsOf: url))
        let notebook = manifest.notebook
        let ids = (notebook.sheets + (notebook.archivedSheets ?? [])).map { $0.id }
        guard manifest.version == version, !notebook.sheets.isEmpty,
              Set(ids).count == ids.count else { throw CocoaError(.fileReadCorruptFile) }
        return manifest
    }

    static func open(_ package: URL) throws -> Notebook {
        guard package.pathExtension.lowercased() == suffix else { throw CocoaError(.fileReadCorruptFile) }
        var notebook = try readManifest(at: package).notebook
        notebook.name = package.deletingPathExtension().lastPathComponent
        notebook.packageURL = package
        notebook.bookmark = try? package.bookmarkData(options: [.minimalBookmark])
        return notebook
    }

    static func resolve(_ notebook: Notebook) -> URL? {
        if let url = notebook.packageURL, files.fileExists(atPath: url.path) { return url }
        if let bookmark = notebook.bookmark {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                       relativeTo: nil, bookmarkDataIsStale: &stale),
               files.fileExists(atPath: resolved.path),
               let record = try? readManifest(at: resolved), record.notebook.documentID == notebook.documentID {
                return resolved
            }
        }
        // Bookmarks do not follow every Finder rename on every volume. A stable document
        // ID can recover a unique sibling, but never guess between multiple copies.
        guard let id = notebook.documentID, let previous = notebook.packageURL,
              let siblings = try? files.contentsOfDirectory(at: previous.deletingLastPathComponent(),
                                                             includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return nil }
        let matches = siblings.filter { candidate in
            candidate.pathExtension.lowercased() == suffix &&
                (try? readManifest(at: candidate).notebook.documentID) == id
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func manifest(for notebook: Notebook) -> Manifest {
        var contents = notebook
        contents.packageURL = nil
        contents.bookmark = nil
        return Manifest(version: version, notebook: contents)
    }

    static func saveMetadata(_ notebook: Notebook, requirePackage: Bool = false) throws {
        guard let url = resolve(notebook) else {
            if requirePackage { throw CocoaError(.fileNoSuchFile) }
            return // Keep links to temporarily missing documents.
        }
        let current = try readManifest(at: url)
        let next = manifest(for: notebook)
        if next != current {
            let existing = Set((current.notebook.sheets + (current.notebook.archivedSheets ?? [])).map { $0.id })
            for sheet in notebook.sheets where !existing.contains(sheet.id) {
                let page = pageURL(sheet, in: url)
                if !files.fileExists(atPath: page.path) { try writePage([], at: page) }
            }
            try encode(next).write(to: url.appendingPathComponent(manifestName), options: .atomic)
        }
    }

    static func create(_ notebook: Notebook, in folder: URL,
                       legacyStrokes: ((Sheet) throws -> [Stroke]?)? = nil,
                       bookmark: Bool = true) throws -> Notebook {
        let safe = notebook.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")
            .union(.controlCharacters)).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = String(safe.drop(while: { $0 == "." }).prefix(64))
        let name = stem.isEmpty ? "Тетрадь" : stem
        var ordinal = 1
        func candidate() -> URL {
            let label = ordinal == 1 ? name : "\(name) \(ordinal)"
            return folder.appendingPathComponent(label, isDirectory: true).appendingPathExtension(suffix)
        }
        while files.fileExists(atPath: candidate().path) { ordinal += 1 }
        let destination = candidate()
        let staging = folder.appendingPathComponent(".package-\(UUID())", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try files.createDirectory(at: staging.appendingPathComponent(pagesName, isDirectory: true), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        var made = notebook
        made.documentID = UUID()
        made.name = destination.deletingPathExtension().lastPathComponent
        for sheet in notebook.sheets + (notebook.archivedSheets ?? []) {
            let url = pageURL(sheet, in: staging)
            try writePage(try legacyStrokes?(sheet) ?? [], at: url)
            _ = try readPage(at: url)
        }
        try encode(manifest(for: made)).write(to: staging.appendingPathComponent(manifestName), options: .atomic)
        _ = try readManifest(at: staging)
        try files.moveItem(at: staging, to: destination)
        made.packageURL = destination
        made.bookmark = bookmark ? (try? destination.bookmarkData(options: [.minimalBookmark])) : nil
        return made
    }
}

struct Library: Codable {
    var notebooks = [Notebook(name: "Моя тетрадь")]
    var archivedNotebooks: [Notebook]?
    var notebookIndex = 0
    var sheetIndex = 0

    static let directory = URL.applicationSupportDirectory.appendingPathComponent("HandNotes", isDirectory: true)

    static func notebooksFolder(in root: URL = directory) -> URL {
        root.appendingPathComponent("Notebooks", isDirectory: true)
    }

    private static func catalog(in folder: URL) -> URL {
        folder.appendingPathComponent(".catalog-v1.json")
    }

    private func validated() throws -> Library {
        if notebooks.isEmpty { return self }
        guard notebooks.indices.contains(notebookIndex), notebooks.allSatisfy({ !$0.sheets.isEmpty }),
              notebooks[notebookIndex].sheets.indices.contains(sheetIndex) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return self
    }

    static func load(in root: URL = directory) throws -> Library {
        let folder = notebooksFolder(in: root), file = catalog(in: folder)
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path) {
            var library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file)).validated()
            for index in library.notebooks.indices {
                let record = library.notebooks[index]
                if let url = NotebookStorage.resolve(record), let notebook = try? NotebookStorage.open(url) {
                    library.notebooks[index] = notebook
                }
            }
            if library.notebooks.indices.contains(library.notebookIndex) {
                library.sheetIndex = min(library.sheetIndex, library.notebooks[library.notebookIndex].sheets.count - 1)
            }
            return library
        }

        // First launch or migration. Stage the entire library next to the destination.
        // Do not remove or rewrite any legacy JSON, even after successful migration.
        let legacyCatalog = root.appendingPathComponent("library.json")
        let hasCatalog = fm.fileExists(atPath: legacyCatalog.path)
        var library = hasCatalog
            ? try JSONDecoder().decode(Library.self, from: Data(contentsOf: legacyCatalog)).validated()
            : Library()
        let firstLegacySheet = hasCatalog ? nil : library.notebooks.first?.sheets.first?.id
        let staging = root.appendingPathComponent(".migration-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        func migrate(_ notebook: Notebook) throws -> Notebook {
            let created = try NotebookStorage.create(notebook, in: staging, legacyStrokes: { sheet in
                let url = root.appendingPathComponent(sheet.id == firstLegacySheet ? "page.json" : sheet.id.uuidString + ".json")
                guard fm.fileExists(atPath: url.path) else { return nil }
                return try JSONDecoder().decode([Stroke].self, from: Data(contentsOf: url))
            }, bookmark: false)
            var record = created
            record.packageURL = folder.appendingPathComponent(created.packageURL!.lastPathComponent, isDirectory: true)
            return record
        }
        library.notebooks = try library.notebooks.map(migrate)
        library.archivedNotebooks = try library.archivedNotebooks?.map(migrate)
        try JSONEncoder().encode(library).write(to: catalog(in: staging), options: .atomic)
        try fm.moveItem(at: staging, to: folder)
        return try load(in: root)
    }

    func save(in root: URL = directory, changedNotebook: Int? = nil) throws {
        if let changedNotebook { try NotebookStorage.saveMetadata(notebooks[changedNotebook]) }
        try JSONEncoder().encode(self).write(to: Self.catalog(in: Self.notebooksFolder(in: root)), options: .atomic)
    }
}
