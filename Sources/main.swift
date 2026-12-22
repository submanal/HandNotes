import AppKit
import ImageIO
import UniformTypeIdentifiers

struct Sample: Codable {
    var point: CGPoint
    var pressure: CGFloat
}

enum InkColor: String, CaseIterable, Codable {
    case white, mint, blue, lilac, amber, coral
    case standardWhite, black, red, orange, yellow, green, primaryBlue, purple

    static let palette: [InkColor] = [.standardWhite, .black, .red, .orange, .yellow, .green, .primaryBlue, .purple]

    var color: NSColor {
        switch self {
        case .white: Theme.color(0xf0f5f8)
        case .mint: Theme.color(0x9cebd5)
        case .blue: Theme.color(0x84b9ff)
        case .lilac: Theme.color(0xcbadfa)
        case .amber: Theme.color(0xf6ca7d)
        case .coral: Theme.color(0xff9297)
        case .standardWhite: Theme.color(0xffffff)
        case .black: Theme.color(0x000000)
        case .red: Theme.color(0xff0000)
        case .orange: Theme.color(0xffa500)
        case .yellow: Theme.color(0xffff00)
        case .green: Theme.color(0x008000)
        case .primaryBlue: Theme.color(0x0000ff)
        case .purple: Theme.color(0x800080)
        }
    }

    var title: String {
        switch self {
        case .white, .standardWhite: "Белый"
        case .mint: "Мятный"
        case .blue: "Голубой"
        case .lilac: "Сиреневый"
        case .amber: "Янтарный"
        case .coral: "Коралловый"
        case .black: "Чёрный"
        case .red: "Красный"
        case .orange: "Оранжевый"
        case .yellow: "Жёлтый"
        case .green: "Зелёный"
        case .primaryBlue: "Синий"
        case .purple: "Фиолетовый"
        }
    }
}

struct InkSettings: Codable {
    var color: InkColor = .standardWhite
    var thickness: CGFloat = 2
    var kind: PenKind?
}

struct Stroke: Codable {
    var samples: [Sample]
    var usesPressure: Bool
    var ink: InkSettings?

    private var penKind: PenKind { ink?.kind ?? .pen }

    func width(_ sample: Sample) -> CGFloat {
        (ink?.thickness ?? 2) * penKind.widthFactor(pressure: usesPressure ? sample.pressure : nil)
    }

    func padding(for sample: Sample) -> CGFloat {
        width(sample) * (penKind.flatTip ? 0.72 : 0.5) + 2
    }

    var bounds: CGRect {
        samples.reduce(CGRect.null) { bounds, sample in
            let radius = padding(for: sample)
            return bounds.union(CGRect(x: sample.point.x - radius, y: sample.point.y - radius,
                                       width: radius * 2, height: radius * 2))
        }
    }

    func erasing(from start: CGPoint, to end: CGPoint, radius: CGFloat) -> [Stroke]? {
        let region = CGRect(origin: start, size: .zero).union(CGRect(origin: end, size: .zero))
            .insetBy(dx: -radius, dy: -radius)
        guard bounds.intersects(region), let first = samples.first else { return nil }

        let axis = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let length = hypot(axis.dx, axis.dy)
        func local(_ point: CGPoint) -> CGPoint {
            let x = point.x - start.x
            let y = point.y - start.y
            guard length > 0 else { return CGPoint(x: x, y: y) }
            return CGPoint(x: (x * axis.dx + y * axis.dy) / length,
                           y: (y * axis.dx - x * axis.dy) / length)
        }
        func inside(_ point: CGPoint, _ reach: CGFloat) -> Bool {
            let nearest = min(length, max(0, point.x))
            return hypot(point.x - nearest, point.y) < reach
        }
        if samples.count == 1 {
            return inside(local(first.point), radius + width(first) / 2) ? [] : nil
        }

        var fragments: [Stroke] = []
        var fragment: [Sample] = []
        var changed = false
        for (from, to) in zip(samples, samples.dropFirst()) {
            let a = local(from.point)
            let b = local(to.point)
            let dx = b.x - a.x
            let dy = b.y - a.y
            let reach = radius + (width(from) + width(to)) / 4
            var cuts: [CGFloat] = [0, 1]
            if dx != 0 { cuts += [-a.x / dx, (length - a.x) / dx] }
            if dy != 0 { cuts += [(-reach - a.y) / dy, (reach - a.y) / dy] }
            let quadratic = dx * dx + dy * dy
            if quadratic > 0 {
                for center in [0, length] {
                    let x = a.x - center
                    let linear = x * dx + a.y * dy
                    let discriminant = linear * linear - quadratic * (x * x + a.y * a.y - reach * reach)
                    if discriminant > 0 {
                        let root = sqrt(discriminant)
                        cuts += [(-linear - root) / quadratic, (-linear + root) / quadratic]
                    }
                }
            }
            cuts = cuts.filter { (0...1).contains($0) }.sorted()
            func sample(at fraction: CGFloat) -> Sample {
                Sample(point: CGPoint(x: from.point.x + (to.point.x - from.point.x) * fraction,
                                      y: from.point.y + (to.point.y - from.point.y) * fraction),
                       pressure: from.pressure + (to.pressure - from.pressure) * fraction)
            }
            for (lower, upper) in zip(cuts, cuts.dropFirst()) where upper - lower > 0.000001 {
                let midpoint = (lower + upper) / 2
                if inside(CGPoint(x: a.x + dx * midpoint, y: a.y + dy * midpoint), reach) {
                    changed = true
                    if !fragment.isEmpty {
                        fragments.append(Stroke(samples: fragment, usesPressure: usesPressure, ink: ink))
                        fragment.removeAll(keepingCapacity: true)
                    }
                } else {
                    if fragment.isEmpty { fragment.append(sample(at: lower)) }
                    fragment.append(sample(at: upper))
                }
            }
        }
        guard changed else { return nil }
        if !fragment.isEmpty { fragments.append(Stroke(samples: fragment, usesPressure: usesPressure, ink: ink)) }
        return fragments
    }

    func straightenedLine() -> Stroke? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let dx = last.point.x - first.point.x
        let dy = last.point.y - first.point.y
        let length = hypot(dx, dy)
        guard length >= 2.5 else { return nil }
        let tolerance = max(1.7, length * 0.12)
        guard samples.allSatisfy({ sample in
            let x = sample.point.x - first.point.x
            let y = sample.point.y - first.point.y
            let along = (x * dx + y * dy) / length
            return abs(x * dy - y * dx) / length <= tolerance
                && (-tolerance...length + tolerance).contains(along)
        }) else { return nil }
        var end = last
        let axisTolerance = max(2.0, length * 0.16)
        if abs(dx) >= abs(dy), abs(dy) <= axisTolerance { end.point.y = first.point.y }
        else if abs(dy) > abs(dx), abs(dx) <= axisTolerance { end.point.x = first.point.x }
        return Stroke(samples: [first, end], usesPressure: usesPressure, ink: ink)
    }

    func translated(by offset: CGPoint) -> Stroke {
        transformed(by: CGAffineTransform(translationX: offset.x, y: offset.y))
    }

    func transformed(by transform: CGAffineTransform) -> Stroke {
        var result = self
        result.samples = samples.map { Sample(point: $0.point.applying(transform), pressure: $0.pressure) }
        let scale = hypot(transform.a, transform.b)
        if abs(scale - 1) > 0.000001 {
            var settings = ink ?? InkSettings(color: .white)
            settings.thickness *= scale
            result.ink = settings
        }
        return result
    }

    func draw(in context: CGContext, dirty: CGRect, highlighted: Bool = false,
              usesLightPaper: Bool? = nil, lightInk: CGColor? = nil) {
        guard let first = samples.first else { return }
        let storedColor = ink?.color ?? .white
        // Neutral white writing stays legible when the paper changes to light.
        let color = ((usesLightPaper ?? !Theme.isDark) && (storedColor == .white || storedColor == .standardWhite))
            ? (lightInk ?? Theme.ink.cgColor) : storedColor.color.cgColor
        context.saveGState()
        let opacity = penKind.opacity
        if opacity < 1 {
            context.setAlpha(opacity)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer {
            if opacity < 1 { context.endTransparencyLayer() }
            context.restoreGState()
        }
        context.setLineCap(penKind.flatTip ? .square : .round)
        context.setFillColor(highlighted ? Theme.accent.cgColor : color)
        context.setStrokeColor(highlighted ? Theme.accent.cgColor : color)
        if penKind == .quill {
            drawQuill(in: context, dirty: dirty)
            return
        }
        var previous = first
        for sample in samples {
            let segment = CGRect(x: min(previous.point.x, sample.point.x),
                                 y: min(previous.point.y, sample.point.y),
                                 width: abs(previous.point.x - sample.point.x),
                                 height: abs(previous.point.y - sample.point.y))
            let padding = max(padding(for: previous), padding(for: sample))
            if segment.insetBy(dx: -padding, dy: -padding).intersects(dirty) {
                let diameter = width(sample)
                let radius = diameter / 2
                let tip = CGRect(x: sample.point.x - radius, y: sample.point.y - radius,
                                 width: diameter, height: diameter)
                if penKind.flatTip { context.fill(tip) }
                else { context.fillEllipse(in: tip) }
                if previous.point != sample.point {
                    context.setLineWidth((width(previous) + diameter) / 2)
                    context.move(to: previous.point)
                    context.addLine(to: sample.point)
                    context.strokePath()
                }
            }
            previous = sample
        }
    }

    // Sweep a fixed, angled, elliptical nib, rather than a round line.
    // The projected nib width varies with travel direction even for a mouse.
    private func drawQuill(in context: CGContext, dirty: CGRect) {
        let angle = -CGFloat.pi / 4
        let ux = cos(angle), uy = sin(angle)
        let vx = -uy, vy = ux
        let minorRatio: CGFloat = 0.17

        func stamp(_ sample: Sample) {
            let a = width(sample) / 2
            context.saveGState()
            context.translateBy(x: sample.point.x, y: sample.point.y)
            context.rotate(by: angle)
            context.fillEllipse(in: CGRect(x: -a, y: -a * minorRatio,
                                           width: 2 * a, height: 2 * a * minorRatio))
            context.restoreGState()
        }
        func support(_ sample: Sample, nx: CGFloat, ny: CGFloat) -> CGPoint {
            let a = width(sample) / 2
            let b = a * minorRatio
            let major = nx * ux + ny * uy
            let minor = nx * vx + ny * vy
            let denominator = hypot(a * major, b * minor)
            guard denominator > 0 else { return .zero }
            return CGPoint(x: (a * a * major * ux + b * b * minor * vx) / denominator,
                           y: (a * a * major * uy + b * b * minor * vy) / denominator)
        }
        guard let first = samples.first else { return }
        if CGRect(origin: first.point, size: .zero).insetBy(dx: -padding(for: first), dy: -padding(for: first)).intersects(dirty) {
            stamp(first)
        }
        for (from, to) in zip(samples, samples.dropFirst()) {
            let pad = max(padding(for: from), padding(for: to))
            let region = CGRect(origin: from.point, size: .zero)
                .union(CGRect(origin: to.point, size: .zero)).insetBy(dx: -pad, dy: -pad)
            guard region.intersects(dirty) else { continue }
            let dx = to.point.x - from.point.x, dy = to.point.y - from.point.y
            let distance = hypot(dx, dy)
            if distance > 0.00001 {
                let nx = -dy / distance, ny = dx / distance
                let a = support(from, nx: nx, ny: ny), b = support(to, nx: nx, ny: ny)
                context.beginPath()
                context.addLines(between: [
                    CGPoint(x: from.point.x + a.x, y: from.point.y + a.y),
                    CGPoint(x: to.point.x + b.x, y: to.point.y + b.y),
                    CGPoint(x: to.point.x - b.x, y: to.point.y - b.y),
                    CGPoint(x: from.point.x - a.x, y: from.point.y - a.y)
                ])
                context.closePath()
                context.fillPath()
            }
            // Round off the corners of the broad nib without leaving gaps.
            stamp(from)
            stamp(to)
        }
    }
}

enum EraserMode: Int {
    case object, area, lasso
}

struct Lasso {
    private(set) var points: [CGPoint]

    var path: CGPath {
        let contour = CGMutablePath()
        contour.addLines(between: points)
        if points.count > 2 { contour.closeSubpath() }
        return contour
    }

    mutating func append(_ point: CGPoint) {
        if let last = points.last, hypot(last.x - point.x, last.y - point.y) < 1 { return }
        points.append(point)
    }

    func selects(_ stroke: Stroke, contour: CGPath) -> Bool {
        guard stroke.bounds.intersects(contour.boundingBoxOfPath) else { return false }
        if stroke.samples.contains(where: { contour.contains($0.point, using: .evenOdd) }) { return true }

        func cross(_ a: CGPoint, _ b: CGPoint) -> CGFloat { a.x * b.y - a.y * b.x }
        func vector(_ from: CGPoint, _ to: CGPoint) -> CGPoint {
            CGPoint(x: to.x - from.x, y: to.y - from.y)
        }
        let edges = Array(zip(points, points.dropFirst() + points.prefix(1)))
        for (start, end) in zip(stroke.samples, stroke.samples.dropFirst()) {
            let ink = vector(start.point, end.point)
            for (a, b) in edges {
                let edge = vector(a, b)
                let offset = vector(start.point, a)
                let determinant = cross(ink, edge)
                guard abs(determinant) > 0.000001 else { continue }
                if (0...1).contains(cross(offset, edge) / determinant),
                   (0...1).contains(cross(offset, ink) / determinant) { return true }
            }
        }
        return false
    }
}

private struct SelectionFrame {
    var center: CGPoint
    var size: CGSize
    var angle: CGFloat = 0

    init(bounds: CGRect) {
        center = CGPoint(x: bounds.midX, y: bounds.midY)
        size = bounds.size
    }

    func point(x: CGFloat, y: CGFloat) -> CGPoint {
        CGPoint(x: center.x + x * cos(angle) - y * sin(angle),
                y: center.y + x * sin(angle) + y * cos(angle))
    }

    func corners(padding: CGFloat) -> [CGPoint] {
        let x = size.width / 2 + padding
        let y = size.height / 2 + padding
        return [point(x: -x, y: -y), point(x: x, y: -y),
                point(x: x, y: y), point(x: -x, y: y)]
    }

    func applying(_ transform: CGAffineTransform) -> SelectionFrame {
        let scale = hypot(transform.a, transform.b)
        var frame = self
        frame.center = center.applying(transform)
        frame.size = CGSize(width: size.width * scale, height: size.height * scale)
        frame.angle += atan2(transform.b, transform.a)
        return frame
    }
}

private struct SelectionDrag {
    enum Mode { case move, resize(anchor: CGPoint), rotate }
    var mode: Mode
    var start: CGPoint
    var frame: SelectionFrame
    var transform = CGAffineTransform.identity
}

final class Paper: NSView {
    static let size = CGSize(width: 680, height: 962)
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var strokes: [Stroke] = []
    private var photos: [PagePhoto] = []
    private var photoCache: [UUID: NSImage] = [:]
    private var selectedPhoto: UUID?
    private var photoDrag: (start: CGPoint, original: CGRect, resizing: Bool)?
    private var photosDirty = false
    private static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init("public.jpeg"), .init("public.heic"), .init("com.compuserve.gif"), .init("org.webmproject.webp")
    ]
    private var selectedPhotoIndex: Int? { photos.firstIndex { $0.id == selectedPhoto } }
    var hasPhotoSelection: Bool { selectedPhotoIndex != nil }
    var canInsertPhoto: Bool { fileURL != nil }

    private func clearPhotoSelection() {
        guard selectedPhoto != nil else { return }
        if let index = selectedPhotoIndex, let drag = photoDrag { photos[index].frame = drag.original }
        selectedPhoto = nil
        photoDrag = nil
        needsDisplay = true
    }
    private var active: Stroke?
    private var handPoint: CGPoint?
    var handActive = false { didSet { invalidateToolCursor() } }
    var onPan: ((CGPoint) -> Void)?
    var onPanEnded: (() -> Void)?
    private var shapeStart: CGPoint?
    var shapeTool: ShapeKind? { didSet { invalidateToolCursor() } }
    private var beforeErase: [Stroke]?
    private var lasso: Lasso?
    private var selectingLasso = false
    private var selection = IndexSet()
    private var selectionDrag: SelectionDrag?
    private var orientedSelection: SelectionFrame?

    private var selectionFrame: CGRect {
        selection.reduce(CGRect.null) { $0.union(strokes[$1].bounds) }
    }
    private static let inkPasteboardType = NSPasteboard.PasteboardType("local.handnotes.strokes")
    private var selectedFrame: SelectionFrame {
        orientedSelection ?? SelectionFrame(bounds: selectionFrame)
    }

    private var handleUnit: CGFloat {
        let width = convert(CGRect(x: 0, y: 0, width: 10, height: 1), to: nil).width
        return 10 / max(0.01, width)
    }

    var selectionActive = false {
        didSet {
            if !selectionActive { clearSelection(); clearPhotoSelection() }
            invalidateToolCursor()
        }
    }

    private func clearSelection() {
        selectionDrag = nil
        orientedSelection = nil
        guard !selection.isEmpty else { return }
        selection.removeAll()
        needsDisplay = true
    }
    private var erasePoint: CGPoint?
    private var erasedInk = false
    private var holdTimer: Timer?
    private var holdPoint: CGPoint?
    private var snapped = false
    private let history = UndoManager()
    var style = PaperStyle.grid { didSet { needsDisplay = true } }
    var eraser = false { didSet { invalidateToolCursor() } }
    var eraserMode = EraserMode.object { didSet { updateEraserCursor(); invalidateToolCursor() } }
    var eraserDiameter: CGFloat = 24 { didSet { updateEraserCursor() } }
    var penInk = InkSettings() {
        didSet {
            if oldValue.kind != penInk.kind { invalidateToolCursor() }
        }
    }
    private var cursorDiameter: CGFloat = 0
    private var eraserCursor: NSCursor?
    var cursorOverlays: (() -> [NSView])?

    private var effectiveEraserDiameter: CGFloat { eraserMode == .area ? eraserDiameter : 16 }

    func updateEraserCursor() {
        let diameter = beforeErase != nil && eraserMode == .area ? max(2, convert(CGRect(x: 0, y: 0, width: effectiveEraserDiameter, height: 1), to: nil).width)
            : 0
        guard abs(diameter - cursorDiameter) >= 0.1 else { return }
        cursorDiameter = diameter
        eraserCursor = diameter > 0 ? Theme.eraserCursor(diameter: diameter) : nil
        window?.invalidateCursorRects(for: self)
    }

    private var toolCursor: NSCursor {
        if handPoint != nil { return .closedHand }
        if handActive { return .openHand }
        guard eraser || beforeErase != nil || lasso != nil else {
            if shapeTool != nil || selectionActive { return .crosshair }
            let kind = penInk.kind ?? .pen
            return (kind == .pen || kind == .quill) ? .arrow : Theme.writingPointer(for: kind)
        }
        switch eraserMode {
        case .object: return Theme.objectEraserPointer
        case .area: return eraserCursor ?? .arrow
        case .lasso: return .crosshair
        }
    }

    func invalidateToolCursor() {
        window?.invalidateCursorRects(for: self)
    }

    private func exposedPaperRects() -> [CGRect] {
        let overlays = (cursorOverlays?() ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        return overlays.reduce([visibleRect]) { rects, overlay in
            let cover = convert(overlay.bounds, from: overlay)
            return rects.flatMap { rect -> [CGRect] in
                let cut = rect.intersection(cover)
                guard !cut.isNull, !cut.isEmpty else { return [rect] }
                return [
                    CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: cut.minY - rect.minY),
                    CGRect(x: rect.minX, y: cut.maxY, width: rect.width, height: rect.maxY - cut.maxY),
                    CGRect(x: rect.minX, y: cut.minY, width: cut.minX - rect.minX, height: cut.height),
                    CGRect(x: cut.maxX, y: cut.minY, width: rect.maxX - cut.maxX, height: cut.height)
                ].filter { !$0.isEmpty }
            }
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for rect in exposedPaperRects() {
            addCursorRect(rect, cursor: toolCursor)
        }
    }

    private func setPressedCursor(at point: CGPoint) {
        let cursor = exposedPaperRects().contains { $0.contains(point) } ? toolCursor : .arrow
        cursor.set()
    }

    var onContact: (() -> Void)?
    var onStatus: ((String) -> Void)?
    var onHistoryChange: (() -> Void)?
    var onPageSaved: ((URL) -> Void)?
    private var fileURL: URL?
    private var hasUnsavedChanges = false

    override var undoManager: UndoManager? { history }

    func open(_ sheet: Sheet, in notebook: Notebook) throws {
        let url = try notebook.pageURL(sheet)
        let contents = try NotebookStorage.readPage(at: url)
        let savedPhotos = try NotebookStorage.readPhotos(at: url)
        clearPhotoSelection()
        photos = savedPhotos
        photoCache.removeAll()
        photosDirty = false
        self.style = notebook.style
        fileURL = url
        strokes = contents
        clearSelection()
        active = nil
        shapeStart = nil
        handPoint = nil
        invalidateToolCursor()
        holdTimer?.invalidate()
        holdTimer = nil
        beforeErase = nil
        lasso = nil
        updateEraserCursor()
        hasUnsavedChanges = false
        history.removeAllActions()
        onHistoryChange?()
        needsDisplay = true
    }

    @discardableResult
    func save() -> Bool {
        guard hasUnsavedChanges || photosDirty else { return true }
        guard let fileURL else { return false }
        do {
            if hasUnsavedChanges {
                try NotebookStorage.writePage(strokes, at: fileURL)
                hasUnsavedChanges = false
            }
            if photosDirty {
                try NotebookStorage.writePhotos(photos, at: fileURL)
                photosDirty = false
            }
            onPageSaved?(fileURL)
            return true
        } catch {
            onStatus?("Не удалось сохранить лист.")
            return false
        }
    }

    private func record(_ previous: [Stroke]) {
        clearSelection()
        hasUnsavedChanges = true
        history.registerUndo(withTarget: self) { paper in
            let current = paper.strokes
            paper.strokes = previous
            paper.needsDisplay = true
            paper.record(current)
        }
        onHistoryChange?()
        save()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(Theme.paper.cgColor)
        context.fill(dirtyRect)
        style.draw(in: context, rect: dirtyRect)
        for photo in photos where photo.frame.intersects(dirtyRect) {
            if let image = photoCache[photo.id] ?? NSImage(data: photo.png) {
                photoCache[photo.id] = image
                image.draw(in: photo.frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        let ink = Theme.ink.cgColor
        context.setFillColor(ink)
        context.setStrokeColor(ink)
        context.setLineCap(.round)
        let transform = selectionDrag?.transform ?? .identity
        for (index, stroke) in strokes.enumerated() {
            let selected = selection.contains(index)
            let mapping = selected ? transform : .identity
            let dirty = dirtyRect.applying(mapping.inverted())
            guard stroke.bounds.intersects(dirty) else { continue }
            context.saveGState()
            context.concatenate(mapping)
            stroke.draw(in: context, dirty: dirty, highlighted: selected)
            context.restoreGState()
        }
        active?.draw(in: context, dirty: dirtyRect)
        if let index = selectedPhotoIndex, selectionActive {
            let frame = photos[index].frame
            let unit = handleUnit
            let side = 10 * unit
            let grip = CGRect(x: frame.maxX - side, y: frame.maxY - side, width: side, height: side)
            context.saveGState()
            context.setLineWidth(1.5 * unit)
            context.setStrokeColor(Theme.accent.cgColor)
            context.stroke(frame)
            context.setFillColor(Theme.paper.cgColor)
            context.fill(grip)
            context.stroke(grip)
            context.restoreGState()
        }
        if hasSelection {
            drawSelectionFrame(selectedFrame.applying(transform), in: context)
        }
        if let lasso {
            context.saveGState()
            let contour = lasso.path
            context.setFillColor(Theme.accent.withAlphaComponent(0.13).cgColor)
            context.addPath(contour)
            context.fillPath(using: .evenOdd)
            context.setStrokeColor(Theme.accent.cgColor)
            context.setLineDash(phase: 0, lengths: [5, 3])
            context.setLineWidth(1)
            context.addPath(contour)
            context.strokePath()
            context.restoreGState()
        }
    }

    private func drawSelectionFrame(_ frame: SelectionFrame, in context: CGContext) {
        let unit = handleUnit
        let corners = frame.corners(padding: 5 * unit)
        let top = frame.point(x: 0, y: -frame.size.height / 2 - 5 * unit)
        let rotation = frame.point(x: 0, y: -frame.size.height / 2 - 23 * unit)
        context.setStrokeColor(Theme.accent.cgColor)
        context.setLineWidth(unit)
        context.addLines(between: corners)
        context.closePath()
        context.move(to: top)
        context.addLine(to: rotation)
        context.strokePath()
        for center in corners + [rotation] {
            let rect = CGRect(x: center.x - 3.5 * unit, y: center.y - 3.5 * unit,
                              width: 7 * unit, height: 7 * unit)
            context.setFillColor(Theme.paper.cgColor)
            context.fillEllipse(in: rect)
            context.strokeEllipse(in: rect)
        }
    }

    private func beginSelectionDrag(at point: CGPoint) -> Bool {
        guard hasSelection else { return false }
        let frame = selectedFrame
        let unit = handleUnit
        let corners = frame.corners(padding: 5 * unit)
        let rotation = frame.point(x: 0, y: -frame.size.height / 2 - 23 * unit)
        func distance(_ handle: CGPoint) -> CGFloat { hypot(point.x - handle.x, point.y - handle.y) }
        let mode: SelectionDrag.Mode
        if distance(rotation) <= 8 * unit {
            mode = .rotate
        } else if let corner = corners.indices.min(by: { distance(corners[$0]) < distance(corners[$1]) }),
                  distance(corners[corner]) <= 8 * unit {
            mode = .resize(anchor: corners[(corner + 2) % 4])
        } else {
            let path = CGMutablePath()
            path.addLines(between: corners)
            path.closeSubpath()
            guard path.contains(point) else { return false }
            mode = .move
        }
        selectionDrag = SelectionDrag(mode: mode, start: point, frame: frame)
        if case .move = mode { NSCursor.closedHand.set() }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        guard fileURL != nil else { return }
        onContact?()
        window?.makeFirstResponder(self)
        if handActive {
            handPoint = event.locationInWindow
            invalidateToolCursor()
            NSCursor.closedHand.set()
            return
        }
        let tablet = event.subtype == .tabletPoint
        if eraser || (tablet && event.pointingDeviceType == .eraser) {
            let point = convert(event.locationInWindow, from: nil)
            if eraserMode == .lasso {
                selectingLasso = false
                lasso = Lasso(points: [point])
                setPressedCursor(at: point)
                return
            }
            beforeErase = strokes
            erasePoint = nil
            erasedInk = false
            updateEraserCursor()
            setPressedCursor(at: point)
            erase(at: point)
        } else if selectionActive {
            let point = convert(event.locationInWindow, from: nil)
            if beginSelectionDrag(at: point) { return }
            if beginPhotoDrag(at: point) { return }
            clearPhotoSelection()
            clearSelection()
            selectingLasso = true
            lasso = Lasso(points: [point])
        } else if shapeTool != nil {
            shapeStart = convert(event.locationInWindow, from: nil)
        } else {
            active = Stroke(samples: [], usesPressure: false, ink: penInk)
            holdPoint = nil
            snapped = false
            append(event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let previous = handPoint {
            let point = event.locationInWindow
            handPoint = point
            onPan?(CGPoint(x: point.x - previous.x, y: point.y - previous.y))
            return
        }
        if photoDrag != nil {
            updatePhotoDrag(to: convert(event.locationInWindow, from: nil))
            return
        }
        if selectionDrag != nil {
            updateSelectionDrag(to: convert(event.locationInWindow, from: nil))
            return
        }
        if var contour = lasso {
            let point = convert(event.locationInWindow, from: nil)
            contour.append(point)
            lasso = contour
            setPressedCursor(at: point)
            setNeedsDisplay(contour.path.boundingBoxOfPath.insetBy(dx: -2, dy: -2))
        } else if beforeErase != nil {
            let point = convert(event.locationInWindow, from: nil)
            setPressedCursor(at: point)
            erase(at: point)
        } else if shapeStart != nil {
            updateShape(to: convert(event.locationInWindow, from: nil))
        } else {
            append(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if handPoint != nil {
            handPoint = nil
            onPanEnded?()
            invalidateToolCursor()
            setPressedCursor(at: convert(event.locationInWindow, from: nil))
            return
        }
        if photoDrag != nil {
            finishPhotoDrag(at: convert(event.locationInWindow, from: nil))
            setPressedCursor(at: convert(event.locationInWindow, from: nil))
            return
        }
        if selectionDrag != nil {
            let point = convert(event.locationInWindow, from: nil)
            updateSelectionDrag(to: point)
            finishSelectionDrag()
            setPressedCursor(at: point)
            return
        }
        holdTimer?.invalidate()
        holdTimer = nil
        if var contour = lasso {
            let point = convert(event.locationInWindow, from: nil)
            contour.append(point)
            lasso = nil
            setPressedCursor(at: point)
            let path = contour.path
            let region = path.boundingBoxOfPath
            setNeedsDisplay(region.insetBy(dx: -2, dy: -2))
            let enclosesArea = contour.points.count >= 3 && region.width >= 3 && region.height >= 3
            if selectingLasso {
                if enclosesArea {
                    selection = IndexSet(strokes.indices.filter { contour.selects(strokes[$0], contour: path) })
                } else if let hit = strokes.lastIndex(where: { $0.erasing(from: point, to: point, radius: 5) != nil }) {
                    selection = IndexSet(integer: hit)
                }
                needsDisplay = true
            } else if enclosesArea {
                let previous = strokes
                strokes.removeAll { stroke in
                    guard contour.selects(stroke, contour: path) else { return false }
                    setNeedsDisplay(stroke.bounds)
                    return true
                }
                if strokes.count != previous.count { record(previous) }
            }
        }
        if let previous = beforeErase {
            beforeErase = nil
            erasePoint = nil
            updateEraserCursor()
            setPressedCursor(at: convert(event.locationInWindow, from: nil))
            if erasedInk { record(previous) }
        }
        if shapeStart != nil {
            updateShape(to: convert(event.locationInWindow, from: nil), placeOnTap: true)
            shapeStart = nil
        }
        if let stroke = active {
            active = nil
            let previous = strokes
            strokes.append(stroke)
            record(previous)
        }
    }

    private func updateSelectionDrag(to point: CGPoint) {
        guard var drag = selectionDrag else { return }
        switch drag.mode {
        case .move:
            let boundsOfInk = selectionFrame
            let dx = point.x - drag.start.x
            let dy = point.y - drag.start.y
            drag.transform = CGAffineTransform(
                translationX: min(max(0, bounds.maxX - boundsOfInk.maxX), max(min(0, bounds.minX - boundsOfInk.minX), dx)),
                y: min(max(0, bounds.maxY - boundsOfInk.maxY), max(min(0, bounds.minY - boundsOfInk.minY), dy))
            )
        case let .resize(anchor):
            let x = drag.start.x - anchor.x
            let y = drag.start.y - anchor.y
            let denominator = max(0.000001, x * x + y * y)
            let projection = ((point.x - anchor.x) * x + (point.y - anchor.y) * y) / denominator
            let scale = max(0.05, min(30, projection))
            drag.transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                               tx: anchor.x * (1 - scale), ty: anchor.y * (1 - scale))
        case .rotate:
            let center = drag.frame.center
            let start = atan2(drag.start.y - center.y, drag.start.x - center.x)
            let end = atan2(point.y - center.y, point.x - center.x)
            let rotation = CGAffineTransform(rotationAngle: end - start)
            let rotatedCenter = center.applying(rotation)
            drag.transform = rotation.concatenating(CGAffineTransform(translationX: center.x - rotatedCenter.x,
                                                                      y: center.y - rotatedCenter.y))
        }
        selectionDrag = drag
        needsDisplay = true
    }

    private func finishSelectionDrag() {
        guard let drag = selectionDrag else { return }
        selectionDrag = nil
        guard drag.transform != .identity else { return }
        let indices = selection
        let previous = strokes
        for index in indices { strokes[index] = strokes[index].transformed(by: drag.transform) }
        record(previous)
        selection = indices
        orientedSelection = drag.frame.applying(drag.transform)
        needsDisplay = true
    }

    func deleteSelection() {
        if let index = selectedPhotoIndex {
            let previous = photos
            clearPhotoSelection()
            photos.remove(at: index)
            recordPhotos(previous)
            return
        }
        guard hasSelection else { return }
        let previous = strokes
        strokes = strokes.enumerated().compactMap { selection.contains($0.offset) ? nil : $0.element }
        record(previous)
    }

    var hasSelection: Bool { !selection.isEmpty }
    var canPasteInk: Bool {
        fileURL != nil && NSPasteboard.general.availableType(from: [Self.inkPasteboardType]) != nil
    }

    func copySelection(to pasteboard: NSPasteboard = .general) {
        guard hasSelection, let data = try? JSONEncoder().encode(selection.map { strokes[$0] }) else { return }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: Self.inkPasteboardType)
    }

    func pasteInk(from pasteboard: NSPasteboard = .general) {
        guard fileURL != nil, let data = pasteboard.data(forType: Self.inkPasteboardType),
              let copied = try? JSONDecoder().decode([Stroke].self, from: data), !copied.isEmpty else { return }
        let frame = copied.reduce(CGRect.null) { $0.union($1.bounds) }
        guard !frame.isNull else { return }
        let dx = min(16, max(0, bounds.maxX - frame.maxX))
        let dy = min(16, max(0, bounds.maxY - frame.maxY))
        let previous = strokes
        strokes += copied.map { $0.translated(by: CGPoint(x: dx, y: dy)) }
        record(previous)
        if selectionActive { selection = IndexSet(integersIn: previous.count..<strokes.count) }
        needsDisplay = true
    }

    func canPastePhoto(from pasteboard: NSPasteboard = .general) -> Bool {
        fileURL != nil && pasteboard.availableType(from: Self.imageTypes + [.fileURL]) != nil
    }

    @discardableResult
    func pastePhoto(from pasteboard: NSPasteboard = .general) -> Bool {
        guard canPastePhoto(from: pasteboard) else { return false }
        for item in pasteboard.pasteboardItems ?? [] {
            for type in Self.imageTypes {
                if let data = item.data(forType: type),
                   let source = CGImageSourceCreateWithData(data as CFData, nil), insertPhoto(source) { return true }
            }
            if let value = item.string(forType: .fileURL), let url = URL(string: value),
               url.isFileURL, importPhoto(at: url) { return true }
        }
        return false
    }

    @discardableResult
    func importPhoto(at url: URL) -> Bool {
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return insertPhoto(source)
    }

    private func insertPhoto(_ source: CGImageSource) -> Bool {
        guard fileURL != nil, let result = PagePhoto.imageData(from: source) else { return false }
        let shown = visibleRect.intersection(bounds)
        let area = shown.width > 20 && shown.height > 20 ? shown : bounds
        guard area.width > 0 && area.height > 0 else { return false }
        let frame = PagePhoto.initialFrame(for: result.size, in: area, page: bounds)
        clearSelection()
        clearPhotoSelection()
        let previous = photos
        let photo = PagePhoto(id: UUID(), png: result.png, frame: frame)
        photos.append(photo)
        selectedPhoto = photo.id
        recordPhotos(previous)
        return true
    }

    @discardableResult
    func beginPhotoDrag(at point: CGPoint) -> Bool {
        let unit = handleUnit
        let existing = selectedPhotoIndex
        let cornerHit = existing.map {
            let frame = photos[$0].frame
            return abs(point.x - frame.maxX) <= 12 * unit && abs(point.y - frame.maxY) <= 12 * unit
        } ?? false
        guard let index = cornerHit ? existing : photos.lastIndex(where: { $0.frame.contains(point) }) else { return false }
        clearSelection()
        selectedPhoto = photos[index].id
        photoDrag = (point, photos[index].frame, cornerHit)
        if !cornerHit && window?.isKeyWindow == true { NSCursor.closedHand.set() }
        needsDisplay = true
        return true
    }

    private func updatePhotoDrag(to point: CGPoint) {
        guard let drag = photoDrag, let index = selectedPhotoIndex else { return }
        let delta = CGPoint(x: point.x - drag.start.x, y: point.y - drag.start.y)
        photos[index].frame = PagePhoto.adjusted(drag.original, by: delta, resizing: drag.resizing, within: bounds)
        needsDisplay = true
    }

    func finishPhotoDrag(at point: CGPoint) {
        updatePhotoDrag(to: point)
        guard let drag = photoDrag, let index = selectedPhotoIndex else { return }
        photoDrag = nil
        guard photos[index].frame != drag.original else { return }
        var previous = photos
        previous[index].frame = drag.original
        recordPhotos(previous)
    }

    private func recordPhotos(_ previous: [PagePhoto]) {
        photosDirty = true
        photoCache = photoCache.filter { entry in photos.contains { $0.id == entry.key } }
        history.registerUndo(withTarget: self) { paper in
            paper.clearPhotoSelection()
            let current = paper.photos
            paper.photos = previous
            paper.recordPhotos(current)
        }
        needsDisplay = true
        onHistoryChange?()
        save()
    }

    private func updateShape(to point: CGPoint, placeOnTap: Bool = false) {
        guard var start = shapeStart, let kind = shapeTool else { return }
        var end = CGPoint(x: min(bounds.maxX, max(bounds.minX, point.x)),
                          y: min(bounds.maxY, max(bounds.minY, point.y)))
        let previous = active?.bounds ?? .null
        if hypot(end.x - start.x, end.y - start.y) < 3 {
            guard placeOnTap else {
                active = nil
                if !previous.isNull { setNeedsDisplay(previous) }
                return
            }
            start.x = min(start.x, bounds.maxX - 56)
            start.y = min(start.y, bounds.maxY - 38)
            end = CGPoint(x: start.x + 56, y: start.y + (kind.directional ? 0 : 38))
        }
        var ink = penInk
        ink.kind = .pen
        let points = kind.points(from: start, to: end)
        active = Stroke(samples: points.map { Sample(point: $0, pressure: 1) }, usesPressure: false, ink: ink)
        if let active { setNeedsDisplay(previous.union(active.bounds)) }
    }

    private func append(_ event: NSEvent) {
        guard active != nil, !snapped else { return }
        let point = convert(event.locationInWindow, from: nil)
        let previous = active?.samples.last?.point ?? point
        active?.samples.append(Sample(point: point, pressure: 1))
        let dirty = CGRect(origin: previous, size: .zero).union(CGRect(origin: point, size: .zero))
        let padding = active?.padding(for: Sample(point: point, pressure: 1)) ?? 4
        setNeedsDisplay(dirty.insetBy(dx: -padding, dy: -padding))
        updateHold(at: point)
    }

    private func updateHold(at point: CGPoint) {
        let windowPoint = convert(point, to: nil)
        if let holdPoint {
            let previous = convert(holdPoint, to: nil)
            if hypot(windowPoint.x - previous.x, windowPoint.y - previous.y) < 3 { return }
        }
        holdPoint = point
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            guard let self, let active = self.active, let line = active.straightenedLine() else { return }
            self.snapped = true
            self.active = line
            self.setNeedsDisplay(active.bounds.union(line.bounds))
        }
    }

    private func erase(at point: CGPoint) {
        let previous = erasePoint ?? point
        erasePoint = point
        let radius = effectiveEraserDiameter / 2
        strokes = strokes.flatMap { stroke -> [Stroke] in
            guard let remaining = stroke.erasing(from: previous, to: point, radius: radius) else { return [stroke] }
            erasedInk = true
            setNeedsDisplay(stroke.bounds)
            return eraserMode == .area ? remaining : []
        }
    }

}

final class Desk: NSView {
    override var isFlipped: Bool { true }
}

final class CanvasClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: CGRect) -> CGRect {
        var result = super.constrainBoundsRect(proposed)
        guard let documentView else { return result }
        let document = documentView.frame
        // A gutter beyond the paper edge lets off-center zoom keep its anchor.
        // Leave part of the sheet in view so it cannot be panned out of reach.
        let visibleWidth = min(document.width, result.width) * 0.25
        let visibleHeight = min(document.height, result.height) * 0.25
        result.origin.x = min(document.maxX - visibleWidth,
                              max(document.minX - result.width + visibleWidth, proposed.minX))
        result.origin.y = min(document.maxY - visibleHeight,
                              max(document.minY - result.height + visibleHeight, proposed.minY))
        return result
    }
}

final class CanvasScrollView: NSScrollView {
    private var zoomTimer: Timer?
    private(set) var zoomTarget: CGFloat?
    private var handTimer: Timer?
    private var handTarget: CGPoint?

    func cancelMotion() {
        zoomTimer?.invalidate()
        zoomTimer = nil
        zoomTarget = nil
        handTimer?.invalidate()
        handTimer = nil
        handTarget = nil
    }

    override func magnify(with event: NSEvent) {
        cancelMotion()
        super.magnify(with: event)
    }

    func smoothMagnify(to scale: CGFloat, anchoredAt anchor: CGPoint) {
        let target = min(maxMagnification, max(minMagnification, scale))
        cancelMotion()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setMagnification(target, centeredAt: anchor)
            return
        }
        let start = magnification
        guard abs(start - target) > 0.0001 else { return }
        zoomTarget = target
        let started = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let progress = min(1, (ProcessInfo.processInfo.systemUptime - started) / 0.14)
            let eased = 1 - pow(1 - progress, 3)
            self.setMagnification(start * pow(target / start, eased), centeredAt: anchor)
            if progress == 1 { self.cancelMotion() }
        }
        zoomTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func dragPaper(by delta: CGPoint) {
        zoomTimer?.invalidate()
        zoomTimer = nil
        zoomTarget = nil
        var bounds = contentView.bounds
        bounds.origin = handTarget ?? bounds.origin
        bounds.origin.x -= delta.x / magnification
        bounds.origin.y += delta.y / magnification * (contentView.isFlipped ? 1 : -1)
        let target = contentView.constrainBoundsRect(bounds).origin
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            moveClip(to: target)
            return
        }
        handTarget = target
        guard handTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            guard let self, let target = self.handTarget else { timer.invalidate(); return }
            let origin = self.contentView.bounds.origin
            let dx = target.x - origin.x
            let dy = target.y - origin.y
            if hypot(dx, dy) * self.magnification < 0.5 {
                self.finishHandDrag()
            } else {
                self.moveClip(to: CGPoint(x: origin.x + dx * 0.65, y: origin.y + dy * 0.65))
            }
        }
        handTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func finishHandDrag() {
        handTimer?.invalidate()
        handTimer = nil
        if let handTarget { moveClip(to: handTarget) }
        handTarget = nil
    }

    private func moveClip(to origin: CGPoint) {
        contentView.setBoundsOrigin(origin)
        reflectScrolledClipView(contentView)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            guard event.scrollingDeltaY != 0 else { return }
            let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.008 : 0.08
            let factor = exp(min(0.35, max(-0.35, event.scrollingDeltaY * sensitivity)))
            let anchor = contentView.convert(event.locationInWindow, from: nil)
            smoothMagnify(to: (zoomTarget ?? magnification) * factor, anchoredAt: anchor)
            return
        }

        // Native wheel scrolling can stop on an axis when the paper fits the viewport.
        // Pan the clip view directly so the gutter remains navigable at every zoom.
        cancelMotion()
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 14
        let scale = unit / magnification
        let clip = contentView
        var bounds = clip.bounds
        bounds.origin.x -= event.scrollingDeltaX * scale
        bounds.origin.y += event.scrollingDeltaY * scale * (clip.isFlipped ? -1 : 1)
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        reflectScrolledClipView(clip)
    }
}

final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let paper = Paper(frame: CGRect(origin: .zero, size: Paper.size))
    private let desk = Desk()
    private let scroll = CanvasScrollView()
    private let zoomReset = NSButton(title: "100%", target: nil, action: nil)
    private var zoomPanel: NSView!
    private var zoomIn: NSButton!
    private var zoomOut: NSButton!
    private var pen: NSButton!
    private var eraser: NSButton!
    private var pagesButton: NSButton!
    private var window: NSWindow!
    private var keyMonitor: Any?
    private var eraserKeyHeld = false
    private var handKeyHeld = false
    private var handSelected = false
    private var handButton: NSButton!
    private var selectionButton: NSButton!
    private var scrollMonitor: Any?
    private var outsideMonitor: Any?
    private var drawerOpen = false
    private var drawerTransition = 0
    private var eraserControls: NSView!
    private var eraserSettingsOpen = false
    private var penSettingsOpen = false
    private var penControls: NSView!
    private var shapesButton: NSButton!
    private var shapeControls: NSView!
    private var shapeButtons: [NSButton] = []
    private var selectedShape = ShapeKind.rectangle
    private var shapeSettingsOpen = false
    private var inkButtons: [InkSwatch] = []
    private let penKinds = NSSegmentedControl()
    private let penThickness = NSSlider(value: 2, minValue: 0.5, maxValue: 12, target: nil, action: nil)
    private let eraserModes = NSSegmentedControl(labels: ["Объект", "Область", "Лассо"], trackingMode: .selectOne,
                                                target: nil, action: nil)
    private let eraserSize = NSSlider(value: 24, minValue: 6, maxValue: 90, target: nil, action: nil)
    private let eraserSizeLabel = NSTextField(labelWithString: "24")
    private var sizeControls: NSStackView!
    private var library: Library?
    private let libraryRows = NSStackView()
    private let libraryPopover = NSPopover()
    private let libraryButton = NSButton(title: "Мои тетради", target: nil, action: nil)
    private let libraryDocument = Desk()
    private var palette: NSView!
    private var drawer: NSView!
    private var themeButton: NSButton!
    private var paletteButtons: [NSButton] = []
    private var paperTiles: [PaperTile] = []
    private var sizeMarkers: [NSView] = []
    private let welcomeLogo = NSImageView()
    private let sheetList = NSScrollView()
    private let sheetDocument = Desk(frame: CGRect(x: 0, y: 0, width: 134, height: 0))
    private let sheetRowStride = SheetPreview.rowHeight + 10
    private var drawerNeedsSelection = true
    private var visibleSheetRows: [Int: SheetPreview] = [:]
    private let sheetThumbnails: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()
    private let sheetThumbnailQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let workspace = NSView()
    private let welcome = NSView()
    private let welcomeTitle = NSTextField(labelWithString: "Твои конспекты")
    private var isWelcome = false
    private var pendingDocuments: [URL] = []
    private var finishedLaunching = false

    func application(_ application: NSApplication, open urls: [URL]) {
        guard finishedLaunching else {
            pendingDocuments.append(contentsOf: urls)
            return
        }
        openDocuments(urls)
    }

    private func openDocuments(_ urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == NotebookStorage.suffix {
            guard var next = library else {
                showLibraryError("Не удалось открыть библиотеку тетрадей.")
                return
            }
            do {
                let location = url.resolvingSymlinksInPath().standardizedFileURL
                let opened = try NotebookStorage.open(location)
                if let index = next.notebooks.firstIndex(where: {
                    NotebookStorage.resolve($0)?.resolvingSymlinksInPath().standardizedFileURL.path == location.path
                }) {
                    next.notebooks[index] = opened
                    next.notebookIndex = index
                } else if let id = opened.documentID,
                          let missing = next.notebooks.firstIndex(where: {
                              $0.documentID == id && NotebookStorage.resolve($0) == nil
                          }) {
                    next.notebooks[missing] = opened
                    next.notebookIndex = missing
                } else {
                    next.notebooks.append(opened)
                    next.notebookIndex = next.notebooks.count - 1
                }
                next.sheetIndex = 0
                navigate(to: next)
            } catch {
                showLibraryError("Не удалось открыть «\(url.lastPathComponent)».")
                return
            }
        }
    }

    @objc private func chooseNotebookFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(exportedAs: "local.handnotes.notebook", conformingTo: .package)]
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] result in
            if result == .OK, let url = panel.url { self?.openDocuments([url]) }
        }
    }

    @objc private func revealNotebookFiles() {
        let folder = Library.notebooksFolder()
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        NSWorkspace.shared.open(folder)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        prepareWindow()
    }

    private func prepareWindow(libraryRoot: URL = Library.directory, present: Bool = true) {
        buildMenu()
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "HandNotes"
        window.minSize = CGSize(width: 855, height: 530)
        NSApp.appearance = Theme.appearance
        window.appearance = Theme.appearance
        window.backgroundColor = Theme.background
        window.center()

        let content = window.contentView!
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor
        NSApp.applicationIconImage = Theme.logo(size: 256)
        for view in [workspace, welcome] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                view.topAnchor.constraint(equalTo: content.topAnchor),
                view.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }
        let undo = iconButton("arrow.uturn.backward", title: "Отменить", action: #selector(undoStroke), inPalette: true)
        let redo = iconButton("arrow.uturn.forward", title: "Повторить", action: #selector(redoStroke), inPalette: true)
        pen = iconButton("pencil.tip", title: "Перо", action: #selector(selectPen), inPalette: true)
        eraser = iconButton("eraser", title: "Ластик", action: #selector(selectEraser), inPalette: true)
        let pageToggle = iconButton("sidebar.left", title: "Показать листы", action: #selector(toggleDrawer), inPalette: true)
        pagesButton = pageToggle
        shapesButton = iconButton("square.on.circle", title: "Фигуры", action: #selector(selectShapes), inPalette: true)
        handButton = iconButton("hand.raised", title: "Ладонь", action: #selector(selectHand), inPalette: true)
        selectionButton = iconButton("lasso", title: "Выделить", action: #selector(selectObjects), inPalette: true)
        paletteButtons = [pageToggle, handButton!, pen!, eraser!, shapesButton!, selectionButton!, undo, redo]
        let buttonSize = CGSize(width: 38, height: 24)
        let buttonSpacing: CGFloat = 5
        let paletteInset: CGFloat = 7
        for button in paletteButtons {
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.layer?.borderWidth = 1
            button.layer?.backgroundColor = Theme.ink.withAlphaComponent(0.075).cgColor
            button.widthAnchor.constraint(equalToConstant: buttonSize.width).isActive = true
            button.heightAnchor.constraint(equalToConstant: buttonSize.height).isActive = true
        }
        let controls = NSStackView(views: paletteButtons)
        controls.alignment = .centerY
        controls.distribution = .fill
        controls.spacing = buttonSpacing
        palette = Theme.glass(controls, radius: 17, inset: paletteInset)
        let paletteWidth = CGFloat(paletteButtons.count) * buttonSize.width
            + CGFloat(paletteButtons.count - 1) * buttonSpacing + 2 * paletteInset

        scroll.contentView = CanvasClipView()
        scroll.contentView.drawsBackground = false
        scroll.drawsBackground = false
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.25
        scroll.maxMagnification = 4
        scroll.documentView = desk
        desk.addSubview(paper)
        paper.wantsLayer = true
        paper.layer?.cornerRadius = 12
        paper.layer?.masksToBounds = true
        paper.layer?.borderWidth = 1
        paper.layer?.borderColor = Theme.guide.cgColor
        scroll.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: workspace.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: workspace.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: workspace.bottomAnchor)
        ])
        buildDrawer()
        buildZoomControls()
        workspace.addSubview(palette, positioned: .above, relativeTo: nil)
        palette.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            palette.widthAnchor.constraint(equalToConstant: paletteWidth),
            palette.heightAnchor.constraint(equalToConstant: buttonSize.height + 2 * paletteInset),
            palette.topAnchor.constraint(equalTo: workspace.topAnchor, constant: 8),
            palette.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 8),
            drawer.topAnchor.constraint(equalTo: palette.bottomAnchor, constant: 8)
        ])
        buildEraserControls()
        buildPenControls()
        buildShapeControls()
        paper.cursorOverlays = { [weak self] in
            guard let self else { return [] }
            return [self.palette, self.drawer, self.eraserControls, self.penControls, self.shapeControls, self.zoomPanel].compactMap { $0 }
        }
        setEraser(false)
        buildWelcome()
        paper.onPan = { [weak self] delta in self?.scroll.dragPaper(by: delta) }
        paper.onPanEnded = { [weak self] in self?.scroll.finishHandDrag() }
        paper.onContact = { [weak self] in
            guard let self, self.eraserSettingsOpen || self.penSettingsOpen || self.shapeSettingsOpen else { return }
            self.eraserSettingsOpen = false
            self.penSettingsOpen = false
            self.shapeSettingsOpen = false
            self.updateToolControls()
        }
        paper.onStatus = { [weak self] in self?.showStatus($0) }
        paper.onPageSaved = { [weak self] url in self?.invalidateThumbnail(at: url) }
        paper.onHistoryChange = { [weak self, weak undo, weak redo] in
            undo?.isEnabled = self?.paper.undoManager?.canUndo == true
            redo?.isEnabled = self?.paper.undoManager?.canRedo == true
        }
        undo.isEnabled = false
        redo.isEnabled = false
        do {
            let stored = try Library.load(in: libraryRoot)
            library = stored
            if !stored.notebooks.isEmpty {
                let notebook = stored.notebooks[stored.notebookIndex]
                try paper.open(notebook.sheets[stored.sheetIndex], in: notebook)
            }
        } catch {
            showStatus("Не удалось открыть тетради.")
        }
        refreshNavigation()
        updateZoom()
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateZoom),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        goHome()

        NotificationCenter.default.addObserver(self, selector: #selector(layoutPaper),
                                               name: NSWindow.didResizeNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(releaseTemporaryTools),
                                               name: NSWindow.didResignKeyNotification, object: window)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleEditorKey(event)
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, !self.isWelcome, event.window === self.window,
                  let container = self.workspace.superview else { return event }
            var hit = self.workspace.hitTest(container.convert(event.locationInWindow, from: nil))
            while let view = hit {
                if view === self.scroll {
                    self.scroll.scrollWheel(with: event)
                    return nil
                }
                hit = view.superview
            }
            return event
        }
        outsideMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.drawerOpen, event.window === self.window else { return event }
            let point = self.workspace.convert(event.locationInWindow, from: nil)
            let toggle = self.pagesButton.convert(self.pagesButton.bounds, to: self.workspace)
            guard !self.drawer.frame.contains(point), !toggle.contains(point) else { return event }
            self.setDrawer(open: false)
            return self.palette.frame.contains(point) ? event : nil
        }
        content.layoutSubtreeIfNeeded()
        layoutPaper()
        if present {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        finishedLaunching = true
        let launchDocuments = pendingDocuments
        pendingDocuments.removeAll()
        openDocuments(launchDocuments)
    }

    #if STORAGE_TEST
    static func runDrawerChecks(in root: URL) throws {
        _ = NSApplication.shared
        let fixture = try NotebookStorage.create(
            Notebook(name: "Проверка панели", sheets: (0..<80).map { _ in Sheet() }),
            in: Library.notebooksFolder(in: root))
        try Library(notebooks: [fixture]).save(in: root)

        let app = App()
        app.prepareWindow(libraryRoot: root, present: false)
        defer {
            app.sheetThumbnailQueue.cancelAllOperations()
            app.window.orderOut(nil)
        }
        app.showEditor()
        if app.penControls.isHidden { app.pen.performClick(nil) }
        try StorageChecks.check(!app.penControls.isHidden && app.penKinds.segmentCount == 6,
                                "Real pen menu exposes six tools")
        try StorageChecks.check(app.penKinds.image(forSegment: PenKind.quill.rawValue) != nil,
                                "Quill has a visible toolbar icon")
        app.penKinds.selectedSegment = PenKind.quill.rawValue
        app.penKinds.sendAction(app.penKinds.action, to: app.penKinds.target)
        try StorageChecks.check(app.paper.penInk.kind == .quill && app.pen.toolTip == "Гусиное перо",
                                "Selecting the quill from menu updates the drawing tool")
        app.penKinds.selectedSegment = PenKind.pen.rawValue
        app.penKinds.sendAction(app.penKinds.action, to: app.penKinds.target)
        try StorageChecks.check(app.paper.penInk.kind == .pen, "Ordinary pen remains available")
        print("PASS: quill menu selection, icon and ordinary pen.")
        app.pagesButton.performClick(nil)
        try StorageChecks.check(app.drawerOpen && !app.drawer.isHidden, "Toolbar button opens the drawer")
        try StorageChecks.check(app.visibleSheetRows[0] != nil && app.visibleSheetRows.count < 10,
                                "Drawer only creates rows near the viewport")
        let pageURL = try fixture.pageURL(fixture.sheets[0])
        let previewKey = app.thumbnailKey(pageURL, style: fixture.style, isDark: Theme.isDark)
        let deadline = Date().addingTimeInterval(2)
        while app.sheetThumbnails.object(forKey: previewKey) == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        try StorageChecks.check(app.sheetThumbnails.object(forKey: previewKey) != nil,
                                "Visible pages receive a rendered thumbnail")
        func checkCaption(_ title: String) throws {
            guard let row = app.visibleSheetRows[0],
                  let caption = row.subviews.compactMap({ $0 as? NSTextField }).first,
                  let preview = row.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.toolTip == title }),
                  let pencil = row.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.toolTip == "Переименовать лист" })
            else { throw StorageChecks.Failure(message: "Expected preview, caption, and pencil") }
            row.layoutSubtreeIfNeeded()
            try StorageChecks.check(caption.stringValue == title && abs(caption.frame.midX - preview.frame.midX) < 0.01,
                                    "Short and long sheet names are centered under the preview")
            let labelRect = caption.alignmentRect(forFrame: caption.frame)
            let pencilRect = pencil.alignmentRect(forFrame: pencil.frame)
            try StorageChecks.check(abs(labelRect.maxX + 4 - pencilRect.minX) < 0.01
                && abs(labelRect.midY - pencilRect.midY) < 0.01
                && abs(preview.frame.minY - labelRect.maxY - 5) < 0.01
                && row.bounds.contains(pencil.frame) && caption.frame.maxX < pencil.frame.minX,
                                    "Pencil aligned with caption, with consistent horizontal and vertical gaps")
            try StorageChecks.check(caption.frame.width > 0 && caption.lineBreakMode == .byTruncatingTail,
                                    "Long captions truncate before the pencil")
        }
        try checkCaption("Лист 1")
        let longTitle = "Очень длинное название листа: интегралы и разбор ошибок"
        app.applySheetName(longTitle, sheetID: fixture.sheets[0].id, notebookID: fixture.documentID)
        try checkCaption(longTitle)
        app.applySheetName("Черновик", sheetID: fixture.sheets[0].id, notebookID: fixture.documentID)
        let labels = app.visibleSheetRows[0]?.subviews.compactMap { ($0 as? NSTextField)?.stringValue } ?? []
        try StorageChecks.check(labels.contains("Черновик"), "Renaming refreshes the visible caption immediately")
        let reopened = try Library.load(in: root)
        try StorageChecks.check(reopened.notebooks[0].sheets[0].name == "Черновик", "Renaming in the editor persists")

        app.sheetDocument.scrollToVisible(CGRect(x: 0, y: 79 * app.sheetRowStride, width: 134, height: 177))
        app.updateVisibleSheetRows()
        try StorageChecks.check(app.visibleSheetRows[79] != nil && app.visibleSheetRows[0] == nil,
                                "Scrolling reuses the viewport rather than rendering all eighty pages")
        app.toggleDrawer()
        app.toggleDrawer()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try StorageChecks.check(app.drawerOpen && !app.drawer.isHidden && app.drawer.layer?.opacity == 1,
                                "Reopening cancels a stale close")
        app.toggleDrawer()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try StorageChecks.check(!app.drawerOpen && app.drawer.isHidden, "Drawer finishes closing")
        print("PASS: drawer toggle, viewport thumbnails, live rename, persistence, scroll, and interrupted close.")
    }
    #endif

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        paper.save() ? .terminateNow : .terminateCancel
    }

    private func iconButton(_ symbol: String, title: String, action: Selector, inPalette: Bool = false) -> NSButton {
        guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title) else {
            return NSButton(title: title, target: self, action: action)
        }
        let button = inPalette ? PaletteButton(image: icon, target: self, action: action)
            : NSButton(image: icon, target: self, action: action)
        button.bezelStyle = .rounded
        button.toolTip = title
        button.setAccessibilityLabel(title)
        return button
    }

    private func showStatus(_ message: String) {
        if message.hasPrefix("Не удалось") { showLibraryError(message) }
    }

    private func buildZoomControls() {
        zoomOut = iconButton("minus", title: "Уменьшить масштаб", action: #selector(decreaseZoom))
        zoomIn = iconButton("plus", title: "Увеличить масштаб", action: #selector(increaseZoom))
        zoomReset.target = self
        zoomReset.action = #selector(resetZoom)
        zoomReset.toolTip = "Подогнать лист по ширине окна"
        zoomReset.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomReset.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let controls = NSStackView(views: [zoomOut, zoomReset, zoomIn])
        controls.spacing = 4
        let panel = Theme.glass(controls, radius: 16, inset: 6)
        zoomPanel = panel
        panel.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.trailingAnchor.constraint(equalTo: workspace.trailingAnchor, constant: -12),
            panel.bottomAnchor.constraint(equalTo: workspace.bottomAnchor, constant: -12)
        ])
    }

    @objc private func updateZoom() {
        paper.updateEraserCursor()
        let percent = Int((scroll.magnification * 100).rounded())
        zoomReset.title = "\(percent)%"
        zoomReset.setAccessibilityLabel("Масштаб \(percent) процентов. Подогнать по ширине")
        zoomIn.isEnabled = !isWelcome && scroll.magnification < scroll.maxMagnification - 0.001
        zoomOut.isEnabled = !isWelcome && scroll.magnification > scroll.minMagnification + 0.001
    }

    private func changeZoom(to scale: CGFloat) {
        guard !isWelcome else { return }
        let clip = scroll.contentView
        let point = clip.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let visible = clip.bounds
        let anchor = CGPoint(x: min(visible.maxX, max(visible.minX, point.x)),
                             y: min(visible.maxY, max(visible.minY, point.y)))
        scroll.smoothMagnify(to: scale, anchoredAt: anchor)
        updateZoom()
    }

    @objc private func decreaseZoom() { changeZoom(to: (scroll.zoomTarget ?? scroll.magnification) / 1.25) }
    @objc private func increaseZoom() { changeZoom(to: (scroll.zoomTarget ?? scroll.magnification) * 1.25) }
    @objc private func resetZoom() {
        guard !isWelcome else { return }
        scroll.cancelMotion()
        scroll.magnification = 1
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        updateZoom()
    }

    private func buildDrawer() {
        let home = iconButton("house", title: "Домой", action: #selector(goHome))
        let add = iconButton("plus", title: "Добавить лист", action: #selector(createSheet))
        let actions = NSStackView(views: [home, add])
        actions.distribution = .equalSpacing
        let list = sheetList
        list.drawsBackground = false
        list.documentView = sheetDocument
        list.contentView.postsBoundsChangedNotifications = true
        list.contentView.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(sheetViewportChanged(_:)),
                                                   name: name, object: list.contentView)
        }
        themeButton = iconButton("sun.max", title: "Светлая тема", action: #selector(toggleTheme))
        themeButton.controlSize = .small
        let footer = NSView()
        footer.addSubview(themeButton)
        themeButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            themeButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            themeButton.topAnchor.constraint(equalTo: footer.topAnchor),
            themeButton.bottomAnchor.constraint(equalTo: footer.bottomAnchor),
            footer.widthAnchor.constraint(equalToConstant: 134)
        ])
        updateThemeButton()
        let body = NSStackView(views: [actions, list, footer])
        body.orientation = .vertical
        body.alignment = .centerX
        body.spacing = 10
        let panel = Theme.glass(body, radius: 18, inset: 8)
        panel.wantsLayer = true
        drawer = panel
        panel.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 8),
            panel.bottomAnchor.constraint(equalTo: workspace.bottomAnchor, constant: -8),
            actions.widthAnchor.constraint(equalToConstant: 134),
            list.widthAnchor.constraint(equalToConstant: 134)
        ])
        panel.isHidden = true
    }

    @objc private func toggleDrawer() { setDrawer(open: !drawerOpen) }

    private func setDrawer(open: Bool, animated: Bool = true) {
        guard drawerOpen != open || !animated else { return }
        drawerOpen = open
        drawerTransition += 1
        let transition = drawerTransition
        pagesButton.setAccessibilityLabel(open ? "Скрыть листы" : "Показать листы")
        pagesButton.contentTintColor = open ? Theme.accent : nil
        let wasHidden = drawer.isHidden
        if !open && wasHidden { return }
        let layer = drawer.layer
        let currentOpacity = wasHidden ? 0 : (layer?.presentation()?.opacity ?? layer?.opacity ?? 1)
        let opacity: Float = open ? 1 : 0
        layer?.removeAnimation(forKey: "drawerFade")
        if open {
            drawer.isHidden = false
            updateToolControls()
            if drawerNeedsSelection {
                workspace.layoutSubtreeIfNeeded()
                scrollDrawerToSelection()
            }
            updateVisibleSheetRows()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.opacity = opacity
        CATransaction.commit()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer, abs(currentOpacity - opacity) > 0.01 else {
            if !open {
                drawer.isHidden = true
                updateToolControls()
            }
            return
        }

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = currentOpacity
        fade.toValue = opacity
        fade.duration = (open ? 0.15 : 0.12) * Double(abs(currentOpacity - opacity))
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "drawerFade")
        if !open {
            DispatchQueue.main.asyncAfter(deadline: .now() + fade.duration) { [weak self] in
                guard let self, !self.drawerOpen, self.drawerTransition == transition else { return }
                self.drawer.isHidden = true
                self.updateToolControls()
            }
        }
    }

    private func sizeMarker(_ diameter: CGFloat) -> NSView {
        let marker = NSView()
        marker.wantsLayer = true
        marker.layer?.backgroundColor = Theme.muted.cgColor
        sizeMarkers.append(marker)
        marker.layer?.cornerRadius = diameter / 2
        marker.widthAnchor.constraint(equalToConstant: diameter).isActive = true
        marker.heightAnchor.constraint(equalToConstant: diameter).isActive = true
        marker.setAccessibilityElement(false)
        return marker
    }

    private func buildEraserControls() {
        eraserModes.selectedSegment = 0
        eraserModes.target = self
        eraserModes.action = #selector(changeEraserMode)
        eraserSize.target = self
        eraserSize.action = #selector(changeEraserSize)
        eraserSize.isContinuous = true
        eraserSize.setAccessibilityLabel("Диаметр ластика")
        eraserSize.widthAnchor.constraint(equalToConstant: 104).isActive = true
        eraserSizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        eraserSizeLabel.widthAnchor.constraint(equalToConstant: 22).isActive = true
        sizeControls = NSStackView(views: [sizeMarker(5), eraserSize, sizeMarker(12), eraserSizeLabel])
        sizeControls.alignment = .centerY
        sizeControls.spacing = 6
        let stack = NSStackView(views: [eraserModes, sizeControls])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        eraserControls = Theme.glass(stack, radius: 16, inset: 9)
        workspace.addSubview(eraserControls)
        eraserControls.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            eraserControls.topAnchor.constraint(equalTo: palette.bottomAnchor, constant: 8),
            eraserControls.centerXAnchor.constraint(equalTo: eraser.centerXAnchor)
        ])
    }

    private func buildPenControls() {
        penKinds.segmentCount = PenKind.allCases.count
        penKinds.trackingMode = .selectOne
        penKinds.target = self
        penKinds.action = #selector(changePenKind)
        penKinds.setAccessibilityLabel("Вид пера")
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        for kind in PenKind.allCases {
            let index = kind.rawValue
            let icon = kind.icon
            penKinds.setImage(icon?.withSymbolConfiguration(iconConfig) ?? icon, forSegment: index)
            penKinds.setToolTip(kind.title, forSegment: index)
            penKinds.setWidth(34, forSegment: index)
        }
        penKinds.selectedSegment = PenKind.pen.rawValue
        inkButtons = InkColor.palette.enumerated().map { index, color in
            let button = InkSwatch(color: color.color, title: color.title, target: self,
                                   action: #selector(changeInkColor(_:)))
            button.tag = index
            return button
        }
        let colors = NSStackView(views: inkButtons)
        colors.spacing = 7
        penThickness.target = self
        penThickness.action = #selector(changePenThickness)
        penThickness.isContinuous = true
        penThickness.setAccessibilityLabel("Толщина пера")
        penThickness.widthAnchor.constraint(equalToConstant: 94).isActive = true
        let thickness = NSStackView(views: [sizeMarker(4), penThickness, sizeMarker(9)])
        thickness.spacing = 6
        thickness.alignment = .centerY
        let stack = NSStackView(views: [penKinds, colors, thickness])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8

        penControls = Theme.glass(stack, radius: 16, inset: 9)
        workspace.addSubview(penControls)
        penControls.translatesAutoresizingMaskIntoConstraints = false
        let center = penControls.centerXAnchor.constraint(equalTo: pen.centerXAnchor)
        center.priority = .defaultHigh
        NSLayoutConstraint.activate([
            center,
            penControls.leadingAnchor.constraint(greaterThanOrEqualTo: workspace.leadingAnchor, constant: 8),
            penControls.topAnchor.constraint(equalTo: palette.bottomAnchor, constant: 8)
        ])
        updateInkSelection()
    }

    private func updateInkSelection() {
        for (index, button) in inkButtons.enumerated() {
            button.selected = InkColor.palette[index] == paper.penInk.color
        }
    }

    @objc private func changeInkColor(_ button: NSButton) {
        paper.penInk.color = InkColor.palette[button.tag]
        updateInkSelection()
    }

    @objc private func changePenKind() {
        let kind = PenKind(rawValue: penKinds.selectedSegment) ?? .pen
        paper.penInk.kind = kind
        pen.image = kind.icon
        pen.toolTip = kind.title
        pen.setAccessibilityLabel(kind.title)
    }

    @objc private func changePenThickness() {
        paper.penInk.thickness = CGFloat((penThickness.doubleValue * 10).rounded() / 10)
    }

    private func buildShapeControls() {
        shapeButtons = ShapeKind.allCases.map { kind in
            let button = PaletteButton(image: kind.icon, target: self, action: #selector(changeShape(_:)))
            button.isBordered = false
            button.tag = kind.rawValue
            button.toolTip = kind.title
            button.setAccessibilityLabel(kind.title)
            button.wantsLayer = true
            button.layer?.cornerRadius = 9
            button.layer?.borderWidth = 1
            button.widthAnchor.constraint(equalToConstant: 40).isActive = true
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            return button
        }
        let rows = stride(from: 0, to: shapeButtons.count, by: 4).map { start in
            let row = NSStackView(views: Array(shapeButtons[start..<start + 4]))
            row.spacing = 5
            return row
        }
        let divider = NSBox()
        divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 175).isActive = true
        let stack = NSStackView(views: [rows[0], divider, rows[1], rows[2]])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 5
        shapeControls = Theme.glass(stack, radius: 16, inset: 9)
        workspace.addSubview(shapeControls)
        shapeControls.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            shapeControls.centerXAnchor.constraint(equalTo: shapesButton.centerXAnchor),
            shapeControls.topAnchor.constraint(equalTo: palette.bottomAnchor, constant: 8)
        ])
        updateShapeSelection()
    }

    private func updateShapeSelection() {
        for button in shapeButtons {
            let selected = button.tag == selectedShape.rawValue
            button.layer?.backgroundColor = (selected
                ? Theme.accent.withAlphaComponent(0.13) : NSColor.clear).cgColor
            button.layer?.borderColor = (selected
                ? Theme.accent.withAlphaComponent(0.28) : NSColor.clear).cgColor
            button.setAccessibilityValue(selected ? "Выбрана" : nil)
        }
    }

    @objc private func changeShape(_ button: NSButton) {
        guard let kind = ShapeKind(rawValue: button.tag) else { return }
        selectedShape = kind
        updateShapeSelection()
        activateShapes(showSettings: false)
        window.makeFirstResponder(paper)
    }

    @objc private func selectShapes() { activateShapes(showSettings: shapeControls.isHidden) }

    private func activateShapes(showSettings: Bool) {
        paper.selectionActive = false
        handSelected = false
        paper.eraser = false
        paper.shapeTool = selectedShape
        shapeSettingsOpen = showSettings
        eraserSettingsOpen = false
        penSettingsOpen = false
        updatePaletteAppearance()
        updateToolControls()
    }

    private func updateToolControls() {
        let shapeWasHidden = shapeControls.isHidden
        shapeControls.isHidden = !shapeSettingsOpen || !drawer.isHidden
        if shapeWasHidden && !shapeControls.isHidden { reveal(shapeControls) }
        let penWasHidden = penControls.isHidden
        penControls.isHidden = !penSettingsOpen || !drawer.isHidden
        if penWasHidden && !penControls.isHidden { reveal(penControls) }
        let wasHidden = eraserControls.isHidden
        let sizeWasHidden = sizeControls.isHidden
        eraserControls.isHidden = !eraserSettingsOpen || !drawer.isHidden
        sizeControls.isHidden = paper.eraserMode != .area
        paper.invalidateToolCursor()
        if wasHidden && !eraserControls.isHidden {
            reveal(eraserControls)
        } else if !eraserControls.isHidden && sizeWasHidden && !sizeControls.isHidden {
            reveal(sizeControls)
        }
    }

    @objc private func changeEraserMode() {
        paper.eraserMode = EraserMode(rawValue: eraserModes.selectedSegment) ?? .object
        updateToolControls()
    }

    @objc private func changeEraserSize() {
        paper.eraserDiameter = CGFloat(eraserSize.integerValue)
        eraserSizeLabel.stringValue = String(eraserSize.integerValue)
    }

    private func refreshNavigation(revealSelection: Bool = true) {
        clearSheetRows()
        guard let library, !library.notebooks.isEmpty else {
            window.title = "HandNotes"
            sheetDocument.frame.size.height = 0
            return
        }
        let notebook = library.notebooks[library.notebookIndex]
        window.title = "HandNotes — " + notebook.name
        let height = max(0, CGFloat(notebook.sheets.count) * sheetRowStride - 10)
        sheetDocument.frame.size = CGSize(width: 134, height: height)
        if revealSelection { drawerNeedsSelection = true }
        if drawerOpen && drawerNeedsSelection { scrollDrawerToSelection() }
        updateVisibleSheetRows()
    }

    private func clearSheetRows() {
        for row in visibleSheetRows.values {
            row.thumbnailJob?.cancel()
            row.removeFromSuperview()
        }
        visibleSheetRows.removeAll()
    }

    private func scrollDrawerToSelection() {
        guard let library, sheetList.contentView.bounds.height > 0 else { return }
        drawerNeedsSelection = false
        sheetDocument.scrollToVisible(CGRect(x: 0, y: CGFloat(library.sheetIndex) * sheetRowStride,
                                             width: 134, height: SheetPreview.rowHeight))
    }

    @objc private func sheetViewportChanged(_ notification: Notification) { updateVisibleSheetRows() }

    private func updateVisibleSheetRows() {
        guard drawerOpen, let library, !library.notebooks.isEmpty else { return }
        let notebook = library.notebooks[library.notebookIndex]
        let viewport = sheetList.documentVisibleRect
        guard viewport.height > 0, !notebook.sheets.isEmpty else { return }
        let start = max(0, min(notebook.sheets.count, Int(floor(viewport.minY / sheetRowStride)) - 1))
        let end = max(start, min(notebook.sheets.count, Int(ceil(viewport.maxY / sheetRowStride)) + 1))
        for index in Array(visibleSheetRows.keys) where !(start..<end).contains(index) {
            removeSheetRow(at: index)
        }
        let isDark = Theme.isDark
        for index in start..<end where visibleSheetRows[index] == nil {
            let sheet = notebook.sheets[index]
            let url = try? notebook.pageURL(sheet)
            let key = url.map { thumbnailKey($0, style: notebook.style, isDark: isDark) }
            let cached = key.flatMap { sheetThumbnails.object(forKey: $0) }
            let row = SheetPreview(image: cached ?? notebook.style.preview, index: index,
                                   title: sheet.title(at: index), selected: index == library.sheetIndex, target: self,
                                   openAction: #selector(changeSheet(_:)), deleteAction: #selector(confirmDeleteSheet(_:)),
                                   renameAction: #selector(renameSheet(_:)))
            row.frame = CGRect(x: 4, y: CGFloat(index) * sheetRowStride, width: 126, height: SheetPreview.rowHeight)
            visibleSheetRows[index] = row
            sheetDocument.addSubview(row)
            if let url, let key, cached == nil {
                enqueueThumbnail(for: url, style: notebook.style, isDark: isDark, key: key, row: row, index: index)
            }
        }
    }

    private func removeSheetRow(at index: Int) {
        guard let row = visibleSheetRows.removeValue(forKey: index) else { return }
        row.thumbnailJob?.cancel()
        row.removeFromSuperview()
    }

    private func thumbnailKey(_ url: URL, style: PaperStyle, isDark: Bool) -> NSString {
        "\(url.path)|\(style.rawValue)|\(isDark)" as NSString
    }

    private func invalidateThumbnail(at url: URL) {
        guard let library, !library.notebooks.isEmpty else { return }
        let notebook = library.notebooks[library.notebookIndex]
        for isDark in [false, true] {
            sheetThumbnails.removeObject(forKey: thumbnailKey(url, style: notebook.style, isDark: isDark))
        }
        removeSheetRow(at: library.sheetIndex)
        updateVisibleSheetRows()
    }

    private func enqueueThumbnail(for url: URL, style: PaperStyle, isDark: Bool, key: NSString,
                                  row: SheetPreview, index: Int) {
        let pageSize = Paper.size
        let size = SheetPreview.pageSize
        let paperColor = Theme.paper.cgColor, guide = Theme.guide.cgColor, ink = Theme.ink.cgColor
        let job = BlockOperation { [weak self, weak row] in
            guard let image = Self.renderSheetThumbnail(url, style: style, pageSize: pageSize, size: size,
                                                        paperColor: paperColor, guide: guide, lightInk: isDark ? nil : ink)
            else { return }
            DispatchQueue.main.async { [weak self, weak row] in
                guard let self, let row, self.visibleSheetRows[index] === row else { return }
                let thumbnail = NSImage(cgImage: image, size: size)
                self.sheetThumbnails.setObject(thumbnail, forKey: key)
                row.showThumbnail(thumbnail)
            }
        }
        row.thumbnailJob = job
        sheetThumbnailQueue.addOperation(job)
    }

    static func renderSheetThumbnail(_ url: URL, style: PaperStyle, pageSize: CGSize, size: CGSize,
                                     paperColor: CGColor, guide: CGColor, lightInk: CGColor?) -> CGImage? {
        let w = Int(size.width * 2), h = Int(size.height * 2)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: CGFloat(w) / pageSize.width, y: -CGFloat(h) / pageSize.height)
        let page = CGRect(origin: .zero, size: pageSize)
        context.setFillColor(paperColor)
        context.fill(page)
        style.draw(in: context, rect: page, guide: guide)
        for photo in (try? NotebookStorage.readPhotos(at: url)) ?? [] {
            guard let source = CGImageSourceCreateWithData(photo.png as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(w, h)
                  ] as CFDictionary) else { continue }
            context.saveGState()
            context.translateBy(x: photo.frame.minX, y: photo.frame.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: photo.frame.size))
            context.restoreGState()
        }
        for stroke in (try? NotebookStorage.readPage(at: url)) ?? [] {
            stroke.draw(in: context, dirty: page, highlighted: false, usesLightPaper: lightInk != nil, lightInk: lightInk)
        }
        return context.makeImage()
    }

    @objc private func renameSheet(_ sender: Any) {
        let index = (sender as? NSButton)?.tag ?? (sender as? NSMenuItem)?.tag
        guard let index, let library, !library.notebooks.isEmpty else { return }
        let notebook = library.notebooks[library.notebookIndex]
        guard notebook.sheets.indices.contains(index) else { return }
        let sheet = notebook.sheets[index]
        let prompt = NSAlert()
        prompt.messageText = "Переименовать лист"
        prompt.informativeText = "Оставьте поле пустым, чтобы вернуть название «Лист \(index + 1)»."
        prompt.addButton(withTitle: "Сохранить")
        prompt.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        let input = NSTextField(frame: CGRect(x: 0, y: 0, width: 270, height: 24))
        input.stringValue = sheet.name ?? ""
        input.placeholderString = sheet.title(at: index)
        prompt.accessoryView = input
        prompt.window.initialFirstResponder = input
        prompt.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.applySheetName(input.stringValue, sheetID: sheet.id, notebookID: notebook.documentID)
        }
    }

    private func applySheetName(_ title: String, sheetID: UUID, notebookID: UUID?) {
        guard var next = library, !next.notebooks.isEmpty else { return }
        var notebook = next.notebooks[next.notebookIndex]
        guard notebook.documentID == notebookID,
              let index = notebook.sheets.firstIndex(where: { $0.id == sheetID }) else { return }
        let previous = notebook.sheets[index].name
        notebook.sheets[index].rename(to: title)
        guard previous != notebook.sheets[index].name else { return }
        do {
            try NotebookStorage.saveMetadata(notebook, requirePackage: true)
            next.notebooks[next.notebookIndex] = notebook
            library = next
            removeSheetRow(at: index)
            updateVisibleSheetRows()
        } catch {
            showLibraryError("Не удалось переименовать лист.")
        }
    }

    @objc private func changeSheet(_ sender: NSButton) {
        setDrawer(open: false)
        guard var next = library, next.sheetIndex != sender.tag else { return }
        next.sheetIndex = sender.tag
        navigate(to: next)
    }

    @objc private func confirmDeleteSheet(_ sender: NSButton) {
        guard let library, library.notebooks[library.notebookIndex].sheets.indices.contains(sender.tag) else { return }
        let index = sender.tag
        let prompt = NSAlert()
        let title = library.notebooks[library.notebookIndex].sheets[index].title(at: index)
        prompt.messageText = "Удалить «\(title)»?"
        prompt.addButton(withTitle: "Отмена")
        prompt.addButton(withTitle: "Удалить").hasDestructiveAction = true
        prompt.beginSheetModal(for: window) { [weak self] result in
            if result == .alertSecondButtonReturn { self?.deleteSheet(at: index) }
        }
    }

    private func deleteSheet(at index: Int) {
        guard var next = library, next.notebooks[next.notebookIndex].sheets.indices.contains(index),
              paper.save() else { return }
        let wasCurrent = index == next.sheetIndex
        var notebook = next.notebooks[next.notebookIndex]
        // Keep the notebook's paper choice even when removing a legacy first sheet.
        notebook.template = notebook.style
        let removed = notebook.sheets.remove(at: index)
        notebook.archivedSheets = (notebook.archivedSheets ?? []) + [removed]
        if notebook.sheets.isEmpty {
            let sheet = Sheet()
            do {
                guard let package = NotebookStorage.resolve(notebook) else { throw CocoaError(.fileNoSuchFile) }
                try NotebookStorage.writePage([], at: NotebookStorage.pageURL(sheet, in: package))
            } catch {
                showLibraryError("Не удалось создать пустой лист.")
                return
            }
            notebook.sheets.append(sheet)
        }
        next.notebooks[next.notebookIndex] = notebook
        if index < next.sheetIndex { next.sheetIndex -= 1 }
        next.sheetIndex = min(next.sheetIndex, notebook.sheets.count - 1)
        if wasCurrent {
            navigate(to: next)
        } else {
            do {
                try next.save(changedNotebook: next.notebookIndex)
                library = next
                refreshNavigation()
            } catch {
                showLibraryError("Не удалось удалить лист.")
            }
        }
    }

    @objc private func openNotebook(_ sender: NSButton) {
        guard var next = library, next.notebooks.indices.contains(sender.tag) else { return }
        if next.notebookIndex != sender.tag { next.sheetIndex = 0 }
        next.notebookIndex = sender.tag
        libraryPopover.close()
        navigate(to: next)
    }

    @objc private func deleteNotebook(_ sender: NSButton) {
        guard let library, library.notebooks.indices.contains(sender.tag) else { return }
        let index = sender.tag
        libraryPopover.close()
        let prompt = NSAlert()
        prompt.messageText = "Удалить «\(library.notebooks[index].name)»?"
        prompt.informativeText = "Тетрадь исчезнет из библиотеки вместе со списком её листов."
        prompt.addButton(withTitle: "Отмена")
        let delete = prompt.addButton(withTitle: "Удалить")
        delete.hasDestructiveAction = true
        prompt.beginSheetModal(for: window) { [weak self] result in
            guard result == .alertSecondButtonReturn else { return }
            self?.archiveNotebook(at: index)
        }
    }

    private func archiveNotebook(at index: Int) {
        guard var next = library, next.notebooks.indices.contains(index), paper.save() else { return }
        let removed = next.notebooks.remove(at: index)
        next.archivedNotebooks = (next.archivedNotebooks ?? []) + [removed]
        if index < next.notebookIndex {
            next.notebookIndex -= 1
        } else if index == next.notebookIndex {
            next.notebookIndex = max(0, min(index, next.notebooks.count - 1))
            next.sheetIndex = 0
        }

        do {
            try next.save()
            library = next
            refreshNavigation()
            refreshLibrary()
        } catch {
            showLibraryError("Не удалось удалить тетрадь.")
        }
    }

    private func showLibraryError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window)
    }

    private func nameNotebook(style: PaperStyle) {
        guard library != nil else { return }
        let prompt = NSAlert()
        prompt.messageText = "Новая тетрадь"
        prompt.informativeText = "Бумага: \(style.title.lowercased())"
        prompt.addButton(withTitle: "Создать")
        prompt.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        let input = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 26))
        input.placeholderString = "Название тетради"
        prompt.accessoryView = input
        prompt.window.initialFirstResponder = input
        prompt.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, var next = self.library else { return }
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else {
                DispatchQueue.main.async { self.nameNotebook(style: style) }
                return
            }
            do {
                let notebook = try NotebookStorage.create(Notebook(name: name, template: style), in: Library.notebooksFolder())
                next.notebooks.append(notebook)
            } catch {
                self.showLibraryError("Не удалось создать файл тетради.")
                return
            }
            next.notebookIndex = next.notebooks.count - 1
            next.sheetIndex = 0
            self.navigate(to: next)
        }
    }

    @objc private func createSheet() {
        guard var next = library else { return }
        let sheet = Sheet()
        do {
            let notebook = next.notebooks[next.notebookIndex]
            guard let package = NotebookStorage.resolve(notebook) else { throw CocoaError(.fileNoSuchFile) }
            _ = try NotebookStorage.open(package)
            try NotebookStorage.writePage([], at: NotebookStorage.pageURL(sheet, in: package))
        } catch {
            showStatus("Не удалось создать лист.")
            return
        }
        next.notebooks[next.notebookIndex].sheets.append(sheet)
        next.sheetIndex = next.notebooks[next.notebookIndex].sheets.count - 1
        navigate(to: next)
    }

    private func navigate(to proposed: Library) {
        var next = proposed
        defer { refreshNavigation() }
        guard paper.save(), let previous = library else { return }
        let oldNotebook = previous.notebooks.indices.contains(previous.notebookIndex)
            ? previous.notebooks[previous.notebookIndex] : nil
        var notebook = next.notebooks[next.notebookIndex]
        do {
            guard let url = NotebookStorage.resolve(notebook) else { throw CocoaError(.fileNoSuchFile) }
            let relocated = try NotebookStorage.open(url)
            if url.path != notebook.packageURL?.path {
                notebook.packageURL = relocated.packageURL
                notebook.bookmark = relocated.bookmark
                notebook.name = relocated.name
                next.notebooks[next.notebookIndex] = notebook
            }
            try paper.open(notebook.sheets[next.sheetIndex], in: notebook)
        } catch {
            if isWelcome { showLibraryError("Не удалось открыть лист.") }
            else { showStatus("Не удалось открыть лист.") }
            return
        }
        do {
            try next.save(changedNotebook: next.notebookIndex)
            library = next
            scroll.cancelMotion()
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            showStatus("")
            showEditor()
            reveal(paper)
        } catch {
            if let oldNotebook { try? paper.open(oldNotebook.sheets[previous.sheetIndex], in: oldNotebook) }
            if isWelcome { showLibraryError("Не удалось сохранить список тетрадей.") }
            else { showStatus("Не удалось сохранить список тетрадей.") }
        }
    }

    private func buildWelcome() {
        welcomeTitle.font = .systemFont(ofSize: 39, weight: .semibold)
        let subtitle = NSTextField(labelWithString: "Выбери бумагу для новой тетради")
        subtitle.font = .systemFont(ofSize: 14)
        subtitle.textColor = .secondaryLabelColor
        paperTiles = PaperStyle.allCases.enumerated().map { index, style in
            let button = PaperTile(style: style, target: self, action: #selector(createFromWelcome(_:)))
            button.tag = index
            return button
        }
        let samples = NSStackView(views: paperTiles)
        samples.spacing = 12
        libraryButton.target = self
        libraryButton.action = #selector(toggleLibrary)
        libraryButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        libraryButton.imagePosition = .imageTrailing
        libraryButton.controlSize = .large
        libraryButton.bezelStyle = .rounded
        configureLibraryPopover()
        welcomeLogo.image = Theme.logo(size: 48)
        welcomeLogo.setAccessibilityElement(false)
        let title = NSStackView(views: [welcomeLogo, welcomeTitle])
        title.spacing = 8
        let stack = NSStackView(views: [title, libraryButton, subtitle, samples])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(28, after: subtitle)
        stack.setCustomSpacing(24, after: libraryButton)
        let glass = Theme.glass(stack, radius: 36, inset: 30)
        welcome.addSubview(glass)
        glass.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            glass.centerXAnchor.constraint(equalTo: welcome.centerXAnchor),
            glass.centerYAnchor.constraint(equalTo: welcome.centerYAnchor)
        ])
    }

    private func configureLibraryPopover() {
        let list = NSScrollView()
        list.drawsBackground = false
        list.documentView = libraryDocument
        libraryDocument.addSubview(libraryRows)
        libraryRows.orientation = .vertical
        libraryRows.alignment = .leading
        libraryRows.distribution = .fill
        libraryRows.spacing = 4
        let controller = NSViewController()
        controller.view = list
        libraryPopover.contentViewController = controller
        libraryPopover.appearance = Theme.appearance
        libraryPopover.behavior = .transient
    }

    @objc private func toggleLibrary() {
        if libraryPopover.isShown {
            libraryPopover.performClose(nil)
            return
        }
        refreshLibrary()
        libraryPopover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        libraryPopover.show(relativeTo: libraryButton.bounds, of: libraryButton, preferredEdge: .minY)
    }

    private func refreshLibrary() {
        for row in libraryRows.arrangedSubviews {
            libraryRows.removeArrangedSubview(row)
            row.removeFromSuperview()
        }

        let notebooks = library?.notebooks ?? []
        let width: CGFloat = 320
        let rowHeight: CGFloat = 38
        let padding: CGFloat = 10
        let height = CGFloat(max(1, notebooks.count)) * (rowHeight + libraryRows.spacing) - libraryRows.spacing
        libraryDocument.frame = CGRect(x: 0, y: 0, width: width, height: height + 2 * padding)
        libraryRows.frame = CGRect(x: padding, y: padding, width: width - 2 * padding, height: height)
        libraryPopover.contentSize = CGSize(width: width, height: min(height, 206) + 2 * padding)

        if notebooks.isEmpty {
            let text = NSTextField(labelWithString: library == nil ? "Не удалось открыть библиотеку." : "Тетрадей пока нет")
            text.alignment = .center
            text.textColor = Theme.muted
            libraryRows.addArrangedSubview(text)
            text.widthAnchor.constraint(equalTo: libraryRows.widthAnchor).isActive = true
            return
        }

        for (index, notebook) in notebooks.enumerated() {
            let open = NSButton(title: notebook.name, target: self, action: #selector(openNotebook(_:)))
            open.alignment = .left
            open.image = NSImage(systemSymbolName: "book.closed", accessibilityDescription: nil)
            open.imagePosition = .imageLeading
            open.bezelStyle = .rounded
            open.cell?.lineBreakMode = .byTruncatingTail
            open.tag = index
            let remove = iconButton("trash", title: "Удалить «\(notebook.name)»", action: #selector(deleteNotebook(_:)))
            remove.tag = index
            let row = NSStackView(views: [open, remove])
            row.spacing = 8
            open.setContentHuggingPriority(.defaultLow, for: .horizontal)
            open.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            libraryRows.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                row.widthAnchor.constraint(equalTo: libraryRows.widthAnchor),
                row.heightAnchor.constraint(equalToConstant: rowHeight),
                remove.widthAnchor.constraint(equalToConstant: 34),
                open.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -42)
            ])
        }
    }

    @objc private func createFromWelcome(_ sender: NSButton) {
        nameNotebook(style: PaperStyle.allCases[sender.tag])
    }

    @objc private func goHome() {
        releaseTemporaryTools()
        scroll.cancelMotion()
        isWelcome = true
        setDrawer(open: false, animated: false)
        refreshLibrary()
        workspace.isHidden = true
        welcome.isHidden = false
        window.makeFirstResponder(nil)
        reveal(welcome)
    }

    @objc private func showEditor() {
        let entering = isWelcome
        isWelcome = false
        welcome.isHidden = true
        workspace.isHidden = false
        window.makeFirstResponder(paper)
        layoutPaper()
        updateZoom()
        if entering { reveal(workspace) }
    }

    private func reveal(_ view: NSView) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        view.wantsLayer = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.32
        fade.toValue = 1.0
        fade.duration = 0.24
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let slide = CASpringAnimation(keyPath: "transform.translation.y")
        slide.fromValue = view === paper ? -5 : -13
        slide.toValue = 0
        slide.stiffness = 270
        slide.damping = 28
        slide.duration = slide.settlingDuration
        view.layer?.add(fade, forKey: "reveal")
        view.layer?.add(slide, forKey: "slide")
    }

    @objc private func layoutPaper() {
        workspace.layoutSubtreeIfNeeded()
        let inset: CGFloat = 8
        let viewportWidth = scroll.bounds.width
        guard viewportWidth > inset * 2 else { return }
        let width = viewportWidth - inset * 2
        let height = width * Paper.size.height / Paper.size.width
        desk.frame = CGRect(x: 0, y: 0, width: viewportWidth, height: height + inset * 2)
        paper.frame = CGRect(x: inset, y: inset, width: width, height: height)
        // Keep ink and event coordinates in the original sheet's coordinate space.
        paper.bounds = CGRect(origin: .zero, size: Paper.size)
        paper.needsDisplay = true
        paper.updateEraserCursor()
        paper.invalidateToolCursor()
    }

    private func handleEditorKey(_ event: NSEvent) -> NSEvent? {
        if event.type == .keyUp {
            if event.keyCode == 14 && eraserKeyHeld {
                releaseEraserKey()
                return nil
            }
            if event.keyCode == 35 && handKeyHeld {
                handKeyHeld = false
                updatePaletteAppearance()
                return nil
            }
            return event
        }
        guard !isWelcome, event.window === window,
              !(window.firstResponder is NSTextView),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
        switch event.keyCode {
        case 51, 117:
            guard paper.hasSelection || paper.hasPhotoSelection else { return event }
            paper.deleteSelection()
        case 14:
            if !eraserKeyHeld && !event.isARepeat {
                eraserKeyHeld = true
                setEraser(true)
            }
        case 35:
            if !handKeyHeld && !event.isARepeat {
                handKeyHeld = true
                hideToolSettings()
                updatePaletteAppearance()
            }
        case 1:
            if !eraserKeyHeld { activateShapes(showSettings: false) }
        default: return event
        }
        return nil
    }

    @objc private func releaseTemporaryTools() {
        if handKeyHeld {
            handKeyHeld = false
            updatePaletteAppearance()
        }
        releaseEraserKey()
    }

    private func hideToolSettings() {
        penSettingsOpen = false
        eraserSettingsOpen = false
        shapeSettingsOpen = false
        updateToolControls()
    }

    @objc private func selectHand() {
        paper.selectionActive = false
        handSelected = true
        hideToolSettings()
        updatePaletteAppearance()
    }

    private func releaseEraserKey() {
        guard eraserKeyHeld else { return }
        eraserKeyHeld = false
        setEraser(false)
    }

    private func setEraser(_ enabled: Bool, showSettings: Bool = false) {
        paper.selectionActive = false
        handSelected = false
        paper.eraser = enabled
        paper.shapeTool = nil
        shapeSettingsOpen = false
        eraserSettingsOpen = enabled && showSettings
        penSettingsOpen = !enabled && showSettings
        updatePaletteAppearance()
        updateToolControls()
    }

    private func updatePaletteAppearance() {
        paper.handActive = (handSelected || handKeyHeld) && !eraserKeyHeld
        let selectedButton = paper.handActive ? handButton
            : (paper.selectionActive ? selectionButton : (paper.shapeTool != nil ? shapesButton : (paper.eraser ? eraser : pen)))
        for button in paletteButtons {
            let selected = button === selectedButton
            button.layer?.backgroundColor = (selected
                ? Theme.accent.withAlphaComponent(0.13) : Theme.ink.withAlphaComponent(0.075)).cgColor
            button.layer?.borderColor = (selected
                ? Theme.accent.withAlphaComponent(0.28) : NSColor.clear).cgColor
            button.setAccessibilityValue(selected ? "Выбран" : nil)
        }
        pagesButton.contentTintColor = drawerOpen ? Theme.accent : nil
    }

    private func updateThemeButton() {
        let title = Theme.isDark ? "Включить светлую тему" : "Включить тёмную тему"
        themeButton.image = NSImage(systemSymbolName: Theme.isDark ? "sun.max" : "moon",
                                    accessibilityDescription: title)
        themeButton.toolTip = title
        themeButton.setAccessibilityLabel(title)
    }

    @objc private func toggleTheme() {
        Theme.isDark.toggle()
        NSApp.appearance = Theme.appearance
        window.appearance = Theme.appearance
        window.backgroundColor = Theme.background
        window.contentView?.layer?.backgroundColor = Theme.background.cgColor
        libraryPopover.appearance = Theme.appearance
        paper.layer?.borderColor = Theme.guide.cgColor
        paper.needsDisplay = true
        for marker in sizeMarkers { marker.layer?.backgroundColor = Theme.muted.cgColor }
        for swatch in inkButtons { swatch.needsDisplay = true }
        for tile in paperTiles { tile.refreshTheme() }
        welcomeLogo.image = Theme.logo(size: 48)
        updatePaletteAppearance()
        updateThemeButton()
        updateShapeSelection()
        refreshNavigation()
    }

    @objc private func selectPen() {
        setEraser(false, showSettings: penControls.isHidden)
    }

    @objc private func selectEraser() {
        setEraser(true, showSettings: eraserControls.isHidden)
    }

    @objc private func selectObjects() {
        setEraser(false)
        paper.selectionActive = true
        updatePaletteAppearance()
        window.makeFirstResponder(paper)
    }

    @objc private func copyInk() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.copy(nil); return }
        if !isWelcome { paper.copySelection() }
    }

    @objc private func pasteInk() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.paste(nil); return }
        guard !isWelcome else { return }
        if paper.canPasteInk { paper.pasteInk() }
        else if paper.pastePhoto() { activatePhotoSelection() }
        else { showStatus("В буфере нет поддерживаемого изображения.") }
    }

    @objc private func choosePhoto() {
        guard !isWelcome, paper.canInsertPhoto else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            if self.paper.importPhoto(at: url) { self.activatePhotoSelection() }
            else { self.showStatus("Не удалось открыть изображение.") }
        }
    }

    private func activatePhotoSelection() {
        // Unlike regular tool switching, keep the just-inserted photo selected.
        handSelected = false
        handKeyHeld = false
        eraserKeyHeld = false
        paper.eraser = false
        paper.shapeTool = nil
        paper.selectionActive = true
        hideToolSettings()
        updatePaletteAppearance()
        window.makeFirstResponder(paper)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let editor = NSApp.keyWindow?.firstResponder as? NSTextView
        switch item.action {
        case #selector(copyInk): return editor != nil || (!isWelcome && paper.hasSelection)
        case #selector(pasteInk): return editor != nil || (!isWelcome && (paper.canPasteInk || paper.canPastePhoto()))
        case #selector(choosePhoto): return !isWelcome && paper.canInsertPhoto
        default: return true
        }
    }

    @objc private func undoStroke() {
        paper.undoManager?.undo()
        paper.onHistoryChange?()
    }
    @objc private func redoStroke() {
        paper.undoManager?.redo()
        paper.onHistoryChange?()
    }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Выйти из HandNotes", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let file = NSMenu(title: "Файл")
        file.addItem(withTitle: "Открыть тетрадь…", action: #selector(chooseNotebookFile), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Показать папку тетрадей в Finder", action: #selector(revealNotebookFiles), keyEquivalent: "").target = self
        fileItem.submenu = file
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Правка")
        let undo = edit.addItem(withTitle: "Отменить", action: #selector(undoStroke), keyEquivalent: "z")
        undo.target = self
        let redo = edit.addItem(withTitle: "Повторить", action: #selector(redoStroke), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        redo.target = self
        edit.addItem(.separator())
        edit.addItem(withTitle: "Копировать", action: #selector(copyInk), keyEquivalent: "c").target = self
        edit.addItem(withTitle: "Вставить", action: #selector(pasteInk), keyEquivalent: "v").target = self
        let photo = edit.addItem(withTitle: "Вставить изображение из файла…", action: #selector(choosePhoto), keyEquivalent: "i")
        photo.keyEquivalentModifierMask = [.command, .shift]
        photo.target = self
        editItem.submenu = edit
        main.addItem(editItem)
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "Вид")
        for (title, action, key) in [
            ("Увеличить масштаб", #selector(increaseZoom), "="),
            ("Уменьшить масштаб", #selector(decreaseZoom), "-"),
            ("По ширине", #selector(resetZoom), "0")
        ] {
            viewMenu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        viewItem.submenu = viewMenu
        main.addItem(viewItem)
        NSApp.mainMenu = main
    }
}

#if STORAGE_TEST
try StorageChecks.run()
#else
let application = NSApplication.shared
let delegate = App()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()

#endif
