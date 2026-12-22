import AppKit

enum StorageChecks {
    struct Failure: Error { var message: String }

    static func check(_ predicate: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !predicate() { throw Failure(message: reason) }
    }

    static func checkQuill(in base: URL) throws {
        try check(PenKind.allCases.map(\.rawValue) == Array(0...5), "Existing pen IDs preserved")
        let ink = InkSettings(color: .black, thickness: 5, kind: .quill)
        func stroke(_ a: CGPoint, _ b: CGPoint) -> Stroke {
            Stroke(samples: [Sample(point: a, pressure: 1), Sample(point: b, pressure: 1)],
                   usesPressure: false, ink: ink)
        }
        let thin = stroke(CGPoint(x: 20, y: 80), CGPoint(x: 80, y: 20))
        let thick = stroke(CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 80))
        func paintedPixels(_ stroke: Stroke) throws -> Int {
            let size = 100
            guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                          bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let data = context.data else { throw Failure(message: "Bitmap allocation") }
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(rect)
            stroke.draw(in: context, dirty: rect, usesLightPaper: true)
            return UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: size * size)
                .filter { $0 < 192 }.count
        }
        let thinPixels = try paintedPixels(thin), thickPixels = try paintedPixels(thick)
        try check(thinPixels > 50 && thickPixels > thinPixels * 3, "Quill direction changes visible width")
        let dot = Stroke(samples: [thick.samples[0]], usesPressure: false, ink: ink)
        try check(paintedPixels(dot) > 0, "Quill draws a dot")
        let path = base.appendingPathComponent("quill.ink")
        try NotebookStorage.writePage([thin, thick, dot], at: path)
        let loaded = try NotebookStorage.readPage(at: path)
        try check(loaded.count == 3 && loaded.allSatisfy { $0.ink?.kind == .quill },
                  "Quill survives saving and reopening")
        try check(paintedPixels(loaded[1]) == thickPixels, "Quill renders identically after reopening")
        let fragments = thick.erasing(from: CGPoint(x: 50, y: 40), to: CGPoint(x: 50, y: 60), radius: 6)
        try check(fragments?.count == 2 && fragments?.allSatisfy { $0.ink?.kind == .quill } == true,
                  "Erasing preserves the quill tool on surviving fragments")
        print("PASS: quill direction, point, round trip and area erasing (\(thinPixels) vs \(thickPixels) dark pixels).")
    }

    static func run() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("HandNotes-storage-test-\(UUID())", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        try App.runDrawerChecks(in: base.appendingPathComponent("drawer-tests", isDirectory: true))
        try checkQuill(in: base)
        let fixture = (0..<700).map { i -> Sample in
            let v = Double(i) * 0.1537317
            return Sample(point: CGPoint(x: v, y: cos(v) * 300), pressure: CGFloat((i % 20)) / 19)
        }
        let strokes = [Stroke(samples: fixture, usesPressure: true, ink: InkSettings(color: .purple, thickness: 3.25, kind: .pen)),
                       Stroke(samples: [fixture[0]], usesPressure: false, ink: nil)]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let ink = try encoder.encode(strokes)
        let json = base.appendingPathComponent("library.json")
        let first = Sheet(), sibling = Sheet(), archived = Sheet()
        let old = Library(notebooks: [
            Notebook(name: "Алгебра", template: .grid, sheets: [first, sibling], archivedSheets: [archived]),
            Notebook(name: "Алгебра")
        ], archivedNotebooks: [Notebook(name: "Архив")], notebookIndex: 0, sheetIndex: 1)
        let oldIndex = try encoder.encode(old)
        try oldIndex.write(to: json)
        let legacy = base.appendingPathComponent(first.id.uuidString + ".json")
        try ink.write(to: legacy)
        try ink.write(to: base.appendingPathComponent(archived.id.uuidString + ".json"))
        var migrated = try Library.load(in: base)
        try check(migrated.notebooks.count == 2 && migrated.sheetIndex == 1, "Catalogue and selected page")
        try check(migrated.archivedNotebooks?.count == 1, "Archived notebook")
        let note = migrated.notebooks[0], note2 = migrated.notebooks[1]
        guard let pkg = note.packageURL, let pkg2 = note2.packageURL else { throw Failure(message: "Missing package") }
        try check(pkg.lastPathComponent == "Алгебра.handnotes" && pkg2 != pkg, "Named packages and collision handling")
        try check(Data(contentsOf: json) == oldIndex && Data(contentsOf: legacy) == ink, "Legacy bytes retained")
        let page = try note.pageURL(first), other = try note.pageURL(sibling), deleted = try note.pageURL(archived)
        try check(encoder.encode(NotebookStorage.readPage(at: page)) == ink, "Exact round trip")
        try check(encoder.encode(NotebookStorage.readPage(at: deleted)) == ink, "Archived ink retained")
        let packedSize = try Data(contentsOf: page).count
        try check(packedSize < ink.count, "Compact binary")
        let otherBytes = try Data(contentsOf: other)
        let notebookPlist = pkg.appendingPathComponent("Notebook.plist")
        let meta = try Data(contentsOf: notebookPlist)
        try NotebookStorage.writePage([], at: page)
        try check(NotebookStorage.readPage(at: page).isEmpty && Data(contentsOf: other) == otherBytes,
                  "Only edited sheet changes")
        try check(Data(contentsOf: notebookPlist) == meta, "Ink does not rewrite metadata")
        try check(Library.load(in: base).notebooks.map { $0.packageURL?.path } == migrated.notebooks.map { $0.packageURL?.path },
                  "Migration is not repeated")

        let duplicateURL = base.appendingPathComponent("Копия.handnotes", isDirectory: true)
        try fm.copyItem(at: pkg, to: duplicateURL)
        let copy = try NotebookStorage.open(duplicateURL)
        try NotebookStorage.writePage(strokes, at: copy.pageURL(first))
        try check(NotebookStorage.readPage(at: page).isEmpty, "Copies edit independently")
        let renamed = base.appendingPathComponent("Переименована.handnotes", isDirectory: true)
        try fm.moveItem(at: duplicateURL, to: renamed)
        let renamedDoc = try NotebookStorage.open(renamed)
        try check(renamedDoc.name == "Переименована" && encoder.encode(NotebookStorage.readPage(at: renamedDoc.pageURL(first))) == ink,
                  "Open a moved or renamed package")

        let newSheet = Sheet()
        migrated.notebooks[0].sheets.append(newSheet)
        try migrated.save(in: base, changedNotebook: 0)
        let reopened = try Library.load(in: base)
        try check(reopened.notebooks[0].sheets.last?.id == newSheet.id, "Added sheet persisted")
        try check(Data(contentsOf: reopened.notebooks[0].pageURL(newSheet)).starts(with: Data("bplist00".utf8)),
                  "New blank sheet is a binary page")

        try check(reopened.notebooks[0].sheets[0].title(at: 0) == "Лист 1", "Old sheets get the default title")
        var named = reopened.notebooks[0]
        named.sheets[0].rename(to: "  Тема 1: интегралы  ")
        try NotebookStorage.saveMetadata(named, requirePackage: true)
        let namedLibrary = try Library.load(in: base)
        let loadedName = namedLibrary.notebooks[0].sheets[0]
        try check(loadedName.name == "Тема 1: интегралы" && loadedName.id == first.id, "Sheet title survives reopen without changing its ID")
        try check(namedLibrary.notebooks[0].sheets[1].name == nil && namedLibrary.notebooks[1].sheets[0].name == nil,
                  "Siblings and other notebooks are unchanged")
        try check(NotebookStorage.readPage(at: page).isEmpty && Data(contentsOf: other) == otherBytes,
                  "Renaming a sheet preserves page contents")
        named.sheets[0].rename(to: "  ")
        try NotebookStorage.saveMetadata(named, requirePackage: true)
        try check(Library.load(in: base).notebooks[0].sheets[0].title(at: 0) == "Лист 1", "Clearing a title restores its default")
        var missing = Notebook(name: "Missing")
        missing.packageURL = base.appendingPathComponent("Missing.handnotes")
        var missingRejected = false
        do { try NotebookStorage.saveMetadata(missing, requirePackage: true) } catch { missingRejected = true }
        try check(missingRejected, "Rename does not silently succeed when the notebook is missing")

        let singleton = base.appendingPathComponent("legacy-singleton", isDirectory: true)
        try fm.createDirectory(at: singleton, withIntermediateDirectories: true)
        let pageJSON = singleton.appendingPathComponent("page.json")
        try ink.write(to: pageJSON)
        let singleLibrary = try Library.load(in: singleton)
        let single = singleLibrary.notebooks[0]
        try check(encoder.encode(NotebookStorage.readPage(at: single.pageURL(single.sheets[0]))) == ink,
                  "Old single page migrated")

        let broken = base.appendingPathComponent("invalid", isDirectory: true)
        try fm.createDirectory(at: broken, withIntermediateDirectories: true)
        let badBytes = Data("not JSON".utf8)
        let badSource = broken.appendingPathComponent("page.json")
        try badBytes.write(to: badSource)
        var rejected = false
        do { _ = try Library.load(in: broken) } catch { rejected = true }
        try check(rejected && Data(contentsOf: badSource) == badBytes &&
                  !fm.fileExists(atPath: Library.notebooksFolder(in: broken).path), "Bad source aborts migration")

        let oldPkg = reopened.notebooks[1]
        guard let oldLocation = oldPkg.packageURL else { throw Failure(message: "Missing path") }
        let newLocation = oldLocation.deletingLastPathComponent().appendingPathComponent("Новый заголовок.handnotes", isDirectory: true)
        try fm.moveItem(at: oldLocation, to: newLocation)
        let reopenedAfterRename = try Library.load(in: base)
        try check(reopenedAfterRename.notebooks[1].packageURL?.resolvingSymlinksInPath().path == newLocation.resolvingSymlinksInPath().path, "Finder rename restored from bookmark")

        let absent = try renamedDoc.pageURL(sibling)
        try fm.removeItem(at: absent)
        var noBlank = false
        do { _ = try NotebookStorage.readPage(at: absent) } catch { noBlank = true }
        try check(noBlank, "Missing sheet isn't silently replaced with blank ink")

        var corrupt = false
        let corruptPage = try renamedDoc.pageURL(first)
        try badBytes.write(to: corruptPage)
        do { _ = try NotebookStorage.readPage(at: corruptPage) } catch { corrupt = true }
        try check(corrupt && Data(contentsOf: corruptPage) == badBytes, "Reject corrupted binary")
        try checkPhotos(in: base)
        print("PASS: layout, migration, archives, round trip, isolated page saves, copying, renaming, and corruption. Ink: \(ink.count) → \(packedSize) bytes.")
    }

    static func checkPhotos(in base: URL) throws {
        _ = NSApplication.shared
        let photoRoot = base.appendingPathComponent("photo-check", isDirectory: true)
        let note = try NotebookStorage.create(Notebook(name: "Pictures", template: .grid), in: photoRoot)
        let sheet = note.sheets[0]
        let page = try note.pageURL(sheet)
        let oldInk = try Data(contentsOf: page)
        try check(NotebookStorage.readPhotos(at: page).isEmpty, "Older ink-only pages open unchanged")

        let pixels = CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pixels.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        pixels.fill(CGRect(x: 0, y: 0, width: 80, height: 20))
        pixels.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        pixels.fill(CGRect(x: 0, y: 20, width: 80, height: 20))
        let png = NSBitmapImageRep(cgImage: pixels.makeImage()!).representation(using: .png, properties: [:])!
        let file = photoRoot.appendingPathComponent("fixture.png")
        try png.write(to: file)
        let pb = NSPasteboard(name: .init("handnotes.test." + UUID().uuidString))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setData(png, forType: .png)
        let paper = Paper(frame: CGRect(origin: .zero, size: Paper.size))
        try paper.open(sheet, in: note)
        paper.selectionActive = true
        paper.undoManager?.groupsByEvent = false
        func change(_ work: () throws -> Void) rethrows {
            paper.undoManager?.beginUndoGrouping()
            defer { paper.undoManager?.endUndoGrouping() }
            try work()
        }

        try change { try check(paper.pastePhoto(from: pb), "Paste image pixels from a named pasteboard") }
        var pictures = try NotebookStorage.readPhotos(at: page)
        try check(pictures.count == 1 && paper.hasPhotoSelection, "Pasted picture saved and selected")
        let first = pictures[0].frame
        try check(abs(first.width / first.height - 2) < 0.0001, "Original photo aspect fitted to the sheet")
        let corner = CGPoint(x: first.maxX - 1, y: first.maxY - 1)
        try change {
            try check(paper.beginPhotoDrag(at: corner), "Bottom-right grip hit")
            paper.finishPhotoDrag(at: CGPoint(x: corner.x - 75, y: corner.y - 37.5))
        }
        pictures = try NotebookStorage.readPhotos(at: page)
        let resized = pictures[0].frame
        try check(resized.width < first.width && resized.origin == first.origin &&
                  abs(resized.width / resized.height - 2) < 0.0001, "Resize persisted proportionally")
        let centre = CGPoint(x: resized.midX, y: resized.midY)
        try change {
            try check(paper.beginPhotoDrag(at: centre), "Photo interior hit")
            paper.finishPhotoDrag(at: CGPoint(x: centre.x + 30, y: centre.y + 20))
        }
        let moved = try NotebookStorage.readPhotos(at: page)[0].frame
        try check(moved.origin == CGPoint(x: resized.minX + 30, y: resized.minY + 20), "Move persisted")
        paper.undoManager?.undo()
        try check(NotebookStorage.readPhotos(at: page)[0].frame == resized, "Undo persisted")
        paper.undoManager?.redo()
        try check(NotebookStorage.readPhotos(at: page)[0].frame == moved, "Redo persisted")
        try change { try check(paper.importPhoto(at: file), "Import a photo file") }
        try check(NotebookStorage.readPhotos(at: page).count == 2, "File import adds a second picture")
        change { paper.deleteSelection() }
        try check(NotebookStorage.readPhotos(at: page).count == 1, "Delete selected picture")

        pb.clearContents()
        pb.writeObjects([file as NSURL])
        try change { try check(paper.pastePhoto(from: pb), "Paste an image file copied in Finder") }
        pb.clearContents()
        pb.setString("normal text", forType: .string)
        try check(!paper.pastePhoto(from: pb), "Plain text is not treated as an image")
        try check(Data(contentsOf: page) == oldInk, "Image editing never rewrites ink")
        let reopened = Paper(frame: CGRect(origin: .zero, size: Paper.size))
        try reopened.open(sheet, in: note)
        try check(NotebookStorage.readPhotos(at: page).count == 2, "Pictures reload with the page")
        let copied = photoRoot.appendingPathComponent("Copied.handnotes", isDirectory: true)
        try FileManager.default.copyItem(at: note.packageURL!, to: copied)
        let copiedNote = try NotebookStorage.open(copied)
        try check(NotebookStorage.readPhotos(at: copiedNote.pageURL(sheet)) == NotebookStorage.readPhotos(at: page),
                  "Photos travel with their notebook package")
        print("PASS: clipboard pixels, Finder clipboard, file import, resize, move, undo/redo, delete, reopen, notebook copy.")

    }
}
