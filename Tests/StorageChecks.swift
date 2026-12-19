import AppKit

enum StorageChecks {
    struct Failure: Error { var message: String }

    static func check(_ predicate: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !predicate() { throw Failure(message: reason) }
    }

    static func run() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("HandNotes-storage-test-\(UUID())", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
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
        print("PASS: layout, migration, archives, round trip, isolated page saves, copying, renaming, and corruption. Ink: \(ink.count) → \(packedSize) bytes.")
    }
}
