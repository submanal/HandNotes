import AppKit

enum PenKind: Int, CaseIterable, Codable {
    case pencil, pen, brush, marker, highlighter, quill // Append: existing raw values are stored in notes.

    var title: String {
        switch self {
        case .pencil: "Карандаш"
        case .pen: "Перо"
        case .brush: "Кисть"
        case .marker: "Маркер"
        case .highlighter: "Выделитель"
        case .quill: "Гусиное перо"
        }
    }

    var icon: NSImage? {
        if self == .marker { return Theme.markerIcon }
        if self == .quill { return Self.quillIcon }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    }

    var symbol: String {
        switch self {
        case .pencil: "pencil"
        case .pen: "pencil.tip"
        case .brush: "paintbrush.pointed"
        case .marker: "marker"
        case .highlighter: "highlighter"
        case .quill: "pencil.tip"
        }
    }

    private static let quillIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let feather = NSBezierPath()
            feather.lineWidth = 1.2
            feather.lineCapStyle = .round
            feather.lineJoinStyle = .round
            feather.move(to: CGPoint(x: 4.5, y: 13.5))
            feather.curve(to: CGPoint(x: 15.5, y: 1.8),
                          controlPoint1: CGPoint(x: 2, y: 6.1), controlPoint2: CGPoint(x: 9.1, y: 1.4))
            feather.curve(to: CGPoint(x: 4.5, y: 13.5),
                          controlPoint1: CGPoint(x: 15.6, y: 9.1), controlPoint2: CGPoint(x: 11.6, y: 15))
            feather.move(to: CGPoint(x: 2.2, y: 16.3))
            feather.line(to: CGPoint(x: 12.6, y: 4.8))
            feather.move(to: CGPoint(x: 7.6, y: 10.3))
            feather.line(to: CGPoint(x: 6.9, y: 6.6))
            feather.move(to: CGPoint(x: 10.2, y: 7.5))
            feather.line(to: CGPoint(x: 13.1, y: 7.7))
            feather.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()

    var opacity: CGFloat {
        switch self {
        case .pencil: 0.74
        case .highlighter: 0.32
        default: 1
        }
    }

    var flatTip: Bool { self == .marker || self == .highlighter }

    func widthFactor(pressure: CGFloat?) -> CGFloat {
        switch self {
        case .pencil: pressure.map { 0.35 + 0.55 * $0 } ?? 0.65
        case .pen: pressure.map { 0.45 + 1.65 * $0 } ?? 1
        case .brush: pressure.map { 0.5 + 2.5 * $0 } ?? 1.8
        case .marker: 2
        case .highlighter: 4
        case .quill: pressure.map { 1.65 + 1.15 * max(0, min(1, $0)) } ?? 2.2
        }
    }
}

enum PaperStyle: String, CaseIterable, Codable {
    case grid, ruled, dots, plain

    var title: String {
        switch self {
        case .grid: "В клетку"
        case .ruled: "В линейку"
        case .dots: "В точку"
        case .plain: "Чистый"
        }
    }

    func draw(in context: CGContext, rect: CGRect, step: CGFloat = 20, guide: CGColor? = nil) {
        let guide = guide ?? Theme.guide.cgColor
        context.setStrokeColor(guide)
        context.setFillColor(guide)
        context.setLineWidth(0.65)
        let xs = Array(stride(from: floor(rect.minX / step) * step, through: rect.maxX, by: step))
        let ys = Array(stride(from: floor(rect.minY / step) * step, through: rect.maxY, by: step))
        if self == .dots {
            for x in xs {
                for y in ys {
                    context.fillEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
                }
            }
            return
        }
        if self == .grid {
            for x in xs {
                context.move(to: CGPoint(x: x, y: rect.minY))
                context.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
        }
        if self == .grid || self == .ruled {
            for y in ys {
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
        context.strokePath()
    }

    var preview: NSImage {
        let size = NSSize(width: 104, height: 72)
        return NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let page = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
            context.saveGState()
            page.addClip()
            Theme.paper.setFill()
            rect.fill()
            self.draw(in: context, rect: rect, step: 10)
            context.restoreGState()
            Theme.guide.setStroke()
            page.stroke()
            return true
        }
    }
}

enum Theme {
    private static let defaults = UserDefaults.standard
    private static let preferenceKey = "HandNotes.darkAppearance"

    static var isDark: Bool {
        get { defaults.object(forKey: preferenceKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: preferenceKey) }
    }

    static var appearance: NSAppearance? { NSAppearance(named: isDark ? .darkAqua : .aqua) }
    static var background: NSColor { color(isDark ? 0x13171f : 0xe7edf1) }
    static var paper: NSColor { color(isDark ? 0x222a34 : 0xfffdfa) }
    static var guide: NSColor { color(isDark ? 0x46525e : 0xc6d1d9) }
    static var ink: NSColor { color(isDark ? 0xf0f5f8 : 0x24313d) }
    static var muted: NSColor { color(isDark ? 0xa8b5c4 : 0x546371) }
    static var accent: NSColor { color(isDark ? 0x9cebd5 : 0x087761) }
    static var hoveredPaper: NSColor { color(isDark ? 0x303d49 : 0xf2f9f6) }

    static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    static func glass(_ body: NSView, radius: CGFloat, inset: CGFloat) -> NSView {
        let surface: NSView
        let container = NSView()
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            glass.tintColor = NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return color(dark ? 0x313f50 : 0xf4f8fa).withAlphaComponent(0.20)
            }
            glass.contentView = container
            surface = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.blendingMode = .withinWindow
            blur.wantsLayer = true
            blur.layer?.cornerRadius = radius
            blur.layer?.masksToBounds = true
            blur.addSubview(container)
            container.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                container.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
                container.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
                container.topAnchor.constraint(equalTo: blur.topAnchor),
                container.bottomAnchor.constraint(equalTo: blur.bottomAnchor)
            ])
            surface = blur
        }
        container.addSubview(body)
        body.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset),
            body.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset),
            body.topAnchor.constraint(equalTo: container.topAnchor, constant: inset),
            body.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -inset)
        ])
        return surface
    }

    static let markerIcon: NSImage = {
        let icon = NSImage(size: CGSize(width: 16, height: 16), flipped: true) { _ in
            NSColor.black.setStroke()
            let barrel = NSBezierPath(roundedRect: CGRect(x: 4.5, y: 1.5, width: 7, height: 9),
                                      xRadius: 2, yRadius: 2)
            barrel.lineWidth = 1.4
            barrel.stroke()
            let tip = NSBezierPath()
            tip.move(to: CGPoint(x: 6, y: 10.5))
            tip.line(to: CGPoint(x: 6, y: 14.5))
            tip.line(to: CGPoint(x: 10, y: 13))
            tip.line(to: CGPoint(x: 10, y: 10.5))
            tip.lineWidth = 1.4
            tip.lineJoinStyle = .round
            tip.stroke()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "Маркер"
        return icon
    }()

    static let penPointer: NSCursor = {
        let tip = CGPoint(x: 4, y: 20)
        let image = NSImage(size: CGSize(width: 24, height: 24), flipped: true) { _ in
            let pen = NSBezierPath()
            pen.move(to: tip)
            pen.line(to: CGPoint(x: 6, y: 14))
            pen.line(to: CGPoint(x: 17, y: 3))
            pen.line(to: CGPoint(x: 21, y: 7))
            pen.line(to: CGPoint(x: 10, y: 18))
            pen.close()
            ink.setFill()
            pen.fill()
            background.setStroke()
            pen.lineWidth = 1.15
            pen.lineJoinStyle = .round
            pen.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: tip)
    }()

    private static let writingPointers: [PenKind: NSCursor] = [
        .pen: penPointer,
        .pencil: writingPointer(tip: CGPoint(x: 4, y: 20), outline: [
            CGPoint(x: 5, y: 15), CGPoint(x: 17, y: 3), CGPoint(x: 21, y: 7), CGPoint(x: 9, y: 19)
        ], detail: [CGPoint(x: 6, y: 15), CGPoint(x: 9, y: 18)]),
        .brush: writingPointer(tip: CGPoint(x: 4, y: 20), outline: [
            CGPoint(x: 5, y: 15), CGPoint(x: 8, y: 12), CGPoint(x: 17, y: 3), CGPoint(x: 21, y: 6),
            CGPoint(x: 13, y: 16), CGPoint(x: 9, y: 19)
        ], detail: [CGPoint(x: 8, y: 12), CGPoint(x: 13, y: 16)]),
        .marker: writingPointer(tip: CGPoint(x: 12, y: 21), outline: [
            CGPoint(x: 9, y: 21), CGPoint(x: 9, y: 16), CGPoint(x: 7, y: 14), CGPoint(x: 7, y: 4),
            CGPoint(x: 9, y: 2), CGPoint(x: 15, y: 2), CGPoint(x: 17, y: 4), CGPoint(x: 17, y: 14),
            CGPoint(x: 15, y: 16), CGPoint(x: 15, y: 21)
        ], detail: [CGPoint(x: 9, y: 16), CGPoint(x: 15, y: 16)]),
        .highlighter: writingPointer(tip: CGPoint(x: 12, y: 20), outline: [
            CGPoint(x: 8, y: 21), CGPoint(x: 8, y: 16), CGPoint(x: 6, y: 14), CGPoint(x: 6, y: 3),
            CGPoint(x: 18, y: 3), CGPoint(x: 18, y: 14), CGPoint(x: 16, y: 16), CGPoint(x: 16, y: 19)
        ], detail: [CGPoint(x: 8, y: 16), CGPoint(x: 16, y: 16)])
    ]

    static func writingPointer(for kind: PenKind) -> NSCursor {
        writingPointers[kind] ?? penPointer
    }

    private static func writingPointer(tip: CGPoint, outline: [CGPoint], detail: [CGPoint]) -> NSCursor {
        let image = NSImage(size: CGSize(width: 24, height: 24), flipped: true) { _ in
            let body = NSBezierPath()
            body.move(to: tip)
            for point in outline { body.line(to: point) }
            body.close()
            ink.setFill()
            body.fill()
            background.setStroke()
            body.lineWidth = 1.15
            body.lineJoinStyle = .round
            body.stroke()
            let seam = NSBezierPath()
            seam.move(to: detail[0])
            seam.line(to: detail[1])
            seam.lineWidth = 1
            seam.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: tip)
    }

    static let objectEraserPointer: NSCursor = {
        let image = NSImage(size: CGSize(width: 24, height: 24), flipped: true) { _ in
            let eraser = NSBezierPath()
            eraser.move(to: CGPoint(x: 3, y: 14))
            eraser.line(to: CGPoint(x: 14, y: 3))
            eraser.line(to: CGPoint(x: 21, y: 10))
            eraser.line(to: CGPoint(x: 10, y: 21))
            eraser.close()
            ink.setFill()
            eraser.fill()
            background.setStroke()
            eraser.lineWidth = 1.2
            eraser.lineJoinStyle = .round
            eraser.stroke()
            let seam = NSBezierPath()
            seam.move(to: CGPoint(x: 8, y: 9))
            seam.line(to: CGPoint(x: 15, y: 16))
            seam.lineWidth = 1.2
            seam.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: 12, y: 12))
    }()

    static func eraserCursor(diameter: CGFloat) -> NSCursor {
        let side = ceil(diameter) + 6
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { rect in
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: (side - diameter) / 2,
                                                        dy: (side - diameter) / 2))
            NSColor.black.withAlphaComponent(0.8).setStroke()
            ring.lineWidth = 3
            ring.stroke()
            ink.setStroke()
            ring.lineWidth = 1.25
            ring.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: side / 2, y: side / 2))
    }

    static func logo(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.scaleBy(x: rect.width / 100, y: rect.height / 100)
            let tile = NSBezierPath(roundedRect: CGRect(x: 8, y: 8, width: 84, height: 84),
                                    xRadius: 22, yRadius: 22)
            paper.setFill()
            tile.fill()
            guide.setStroke()
            tile.lineWidth = 1
            tile.stroke()
            let notebook = NSBezierPath(roundedRect: CGRect(x: 30, y: 28, width: 39, height: 44),
                                        xRadius: 7, yRadius: 7)
            ink.setStroke()
            notebook.lineWidth = 2.5
            notebook.stroke()
            context.setLineCap(.round)
            context.setLineWidth(2.5)
            context.setStrokeColor(guide.cgColor)
            context.move(to: CGPoint(x: 39, y: 29))
            context.addLine(to: CGPoint(x: 39, y: 71))
            context.strokePath()
            context.setStrokeColor(accent.cgColor)
            context.setLineWidth(3)
            context.move(to: CGPoint(x: 46, y: 51))
            context.addCurve(to: CGPoint(x: 62, y: 56), control1: CGPoint(x: 52, y: 63),
                             control2: CGPoint(x: 53, y: 44))
            context.strokePath()
            context.restoreGState()
            return true
        }
    }
}

final class PaperTile: NSButton {
    private let thumbnail: NSImageView
    private let style: PaperStyle
    private var hoverArea: NSTrackingArea?
    private var hovering = false

    init(style: PaperStyle, target: AnyObject, action: Selector) {
        self.style = style
        thumbnail = NSImageView(image: style.preview)
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        title = ""

        focusRingType = .exterior
        setAccessibilityLabel(style.title)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.borderWidth = 1
        layer?.backgroundColor = Theme.paper.cgColor
        layer?.borderColor = Theme.guide.withAlphaComponent(0.66).cgColor

        let label = NSTextField(labelWithString: style.title)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.alignment = .center
        label.setAccessibilityElement(false)
        thumbnail.setAccessibilityElement(false)
        let contents = NSStackView(views: [thumbnail, label])
        contents.orientation = .vertical
        contents.alignment = .centerX
        contents.spacing = 12
        addSubview(contents)
        contents.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 126),
            heightAnchor.constraint(equalToConstant: 128),
            thumbnail.widthAnchor.constraint(equalToConstant: 88),
            thumbnail.heightAnchor.constraint(equalToConstant: 60),
            contents.centerXAnchor.constraint(equalTo: centerXAnchor),
            contents.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(equalTo: widthAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateSurface()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateSurface()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        updateSurface(pressed: flag)
    }

    func refreshTheme() {
        thumbnail.image = style.preview
        updateSurface(animated: false)
    }

    private func updateSurface(pressed: Bool = false, animated: Bool = true) {
        guard let layer else { return }
        let current = layer.presentation()?.value(forKeyPath: "transform.scale") ?? 1
        let scale = pressed ? 0.96 : hovering ? 1.035 : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = (hovering ? Theme.hoveredPaper : Theme.paper).cgColor
        layer.borderColor = (hovering ? Theme.accent.withAlphaComponent(0.66) :
                                Theme.guide.withAlphaComponent(0.66)).cgColor
        let allowMotion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let animate = animated && allowMotion
        layer.setValue(allowMotion ? scale : 1, forKeyPath: "transform.scale")
        CATransaction.commit()
        guard animate else { return }
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = current
        spring.toValue = scale
        spring.stiffness = 410
        spring.damping = 30
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "tileScale")
    }
}

final class SheetPreview: NSView {
    static let pageSize = CGSize(width: 108, height: 153)
    static let rowHeight: CGFloat = 177
    private let page: NSButton
    private let remove: NSButton
    var thumbnailJob: Operation?

    func showThumbnail(_ image: NSImage) { page.image = image }

    init(image: NSImage, index: Int, title: String, selected: Bool, target: AnyObject,
         openAction: Selector, deleteAction: Selector, renameAction: Selector) {
        page = NSButton(image: image, target: target, action: openAction)
        remove = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)!,
                          target: target, action: deleteAction)
        super.init(frame: .zero)
        page.tag = index
        page.toolTip = title
        page.isBordered = false
        page.imageScaling = .scaleAxesIndependently
        page.setAccessibilityLabel(title)
        page.wantsLayer = true
        page.layer?.cornerRadius = 5
        page.layer?.masksToBounds = true
        page.layer?.borderWidth = selected ? 2 : 1
        page.layer?.borderColor = (selected ? Theme.accent : Theme.guide).cgColor
        let caption = NSTextField(labelWithString: title)
        caption.font = .systemFont(ofSize: 11, weight: selected ? .semibold : .regular)
        caption.textColor = selected ? Theme.accent : Theme.muted
        caption.setAccessibilityElement(false)
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingTail
        caption.toolTip = title
        let rename = NSButton(image: NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)!,
                              target: target, action: renameAction)
        rename.tag = index
        rename.isBordered = false
        rename.contentTintColor = Theme.muted
        rename.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        rename.toolTip = "Переименовать лист"
        rename.setAccessibilityLabel("Переименовать «\(title)»")
        let menu = NSMenu()
        let renameItem = NSMenuItem(title: "Переименовать лист…", action: renameAction, keyEquivalent: "")
        renameItem.target = target
        renameItem.tag = index
        menu.addItem(renameItem)
        page.menu = menu

        remove.tag = index
        remove.isBordered = false
        remove.contentTintColor = Theme.ink
        remove.setAccessibilityLabel("Удалить лист \(index + 1)")
        remove.isHidden = true
        remove.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        page.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
        for view in [page, caption, rename, remove] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            page.centerXAnchor.constraint(equalTo: centerXAnchor),
            page.widthAnchor.constraint(equalToConstant: Self.pageSize.width),
            page.heightAnchor.constraint(equalToConstant: Self.pageSize.height),
            // Reserve the same space on both sides, so the pencil never shifts the title.
            caption.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            caption.trailingAnchor.constraint(equalTo: rename.leadingAnchor, constant: -4),
            caption.topAnchor.constraint(equalTo: page.bottomAnchor, constant: 5),
            rename.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            rename.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
            rename.widthAnchor.constraint(equalToConstant: 19),
            rename.heightAnchor.constraint(equalToConstant: 16),
            remove.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 4),
            remove.topAnchor.constraint(equalTo: page.topAnchor, constant: 4),
            remove.widthAnchor.constraint(equalToConstant: 22),
            remove.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard let window, window.isKeyWindow else {
            remove.isHidden = true
            return
        }
        updateDeleteVisibility(at: window.mouseLocationOutsideOfEventStream)
    }

    override func mouseEntered(with event: NSEvent) { updateDeleteVisibility(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { updateDeleteVisibility(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { remove.isHidden = true }

    private func updateDeleteVisibility(at point: NSPoint) {
        remove.isHidden = !page.visibleRect.contains(page.convert(point, from: nil))
    }
}

final class PaletteButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

final class InkSwatch: NSButton {
    private let color: NSColor

    var selected = false {
        didSet {
            setAccessibilityValue(selected ? "Выбран" : nil)
            needsDisplay = true
        }
    }

    init(color: NSColor, title: String, target: AnyObject, action: Selector) {
        self.color = color
        super.init(frame: .zero)
        self.title = ""
        self.target = target
        self.action = action
        isBordered = false
        setAccessibilityLabel(title)
        toolTip = title
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let swatch = NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4))
        color.setFill()
        swatch.fill()
        Theme.ink.withAlphaComponent(0.18).setStroke()
        swatch.lineWidth = 0.75
        swatch.stroke()
        if selected {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            Theme.ink.withAlphaComponent(0.8).setStroke()
            ring.lineWidth = 1
            ring.stroke()
        }
    }
}

enum ShapeKind: Int, CaseIterable {
    case line, arrow, elbowArrow, outlinedArrow
    case rectangle, roundedRectangle, ellipse, diamond
    case star, triangle, callout, blockArrow

    var title: String {
        switch self {
        case .line: "Линия"
        case .arrow: "Стрелка"
        case .elbowArrow: "Угловая стрелка"
        case .outlinedArrow: "Контурная стрелка"
        case .rectangle: "Прямоугольник"
        case .roundedRectangle: "Скруглённый прямоугольник"
        case .ellipse: "Эллипс"
        case .diamond: "Ромб"
        case .star: "Звезда"
        case .triangle: "Треугольник"
        case .callout: "Выноска"
        case .blockArrow: "Блочная стрелка"
        }
    }

    var directional: Bool { rawValue <= ShapeKind.outlinedArrow.rawValue }

    func points(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return [] }
        if self == .line { return [start, end] }
        if self == .arrow || self == .elbowArrow || self == .outlinedArrow {
            var shaft = [start, end]
            if self == .elbowArrow {
                let middleX = (start.x + end.x) / 2
                shaft = [start, CGPoint(x: middleX, y: start.y), CGPoint(x: middleX, y: end.y), end]
            }
            let tail = shaft.dropLast().last { hypot(end.x - $0.x, end.y - $0.y) > 0.01 } ?? start
            let segment = hypot(end.x - tail.x, end.y - tail.y)
            let ux = (end.x - tail.x) / segment
            let uy = (end.y - tail.y) / segment
            let head = min(segment * 0.7, min(22, max(5, length * 0.30)))
            func offset(_ backward: CGFloat, _ side: CGFloat) -> CGPoint {
                CGPoint(x: end.x - ux * backward - uy * side, y: end.y - uy * backward + ux * side)
            }
            let wing = head * 0.55
            if self == .outlinedArrow {
                let neck = head * 0.23
                return [end, offset(head, wing), offset(head, neck), offset(length, neck),
                        offset(length, -neck), offset(head, -neck), offset(head, -wing), end]
            }
            return shaft + [offset(head, wing), end, offset(head, -wing)]
        }

        let left = min(start.x, end.x)
        let top = min(start.y, end.y)
        let width = abs(dx)
        let height = abs(dy)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: left + x * width, y: top + y * height)
        }
        let outline: [CGPoint]
        switch self {
        case .rectangle:
            outline = [point(0, 0), point(1, 0), point(1, 1), point(0, 1)]
        case .roundedRectangle:
            let corner = min(width, height) * 0.19
            let centers = [CGPoint(x: left + width - corner, y: top + corner),
                           CGPoint(x: left + width - corner, y: top + height - corner),
                           CGPoint(x: left + corner, y: top + height - corner),
                           CGPoint(x: left + corner, y: top + corner)]
            outline = centers.enumerated().flatMap { index, center in
                (0...6).map { step in
                    let angle = (CGFloat(index - 1) + CGFloat(step) / 6) * .pi / 2
                    return CGPoint(x: center.x + cos(angle) * corner, y: center.y + sin(angle) * corner)
                }
            }
        case .ellipse:
            outline = (0..<64).map {
                let angle = CGFloat($0) * .pi / 32
                return point(0.5 + cos(angle) / 2, 0.5 + sin(angle) / 2)
            }
        case .diamond:
            outline = [point(0.5, 0), point(1, 0.5), point(0.5, 1), point(0, 0.5)]
        case .star:
            outline = (0..<10).map {
                let angle = CGFloat($0) * .pi / 5 - .pi / 2
                let radius: CGFloat = $0.isMultiple(of: 2) ? 0.5 : 0.23
                return point(0.5 + cos(angle) * radius, 0.52 + sin(angle) * radius)
            }
        case .triangle:
            outline = [point(0.5, 0), point(1, 1), point(0, 1)]
        case .callout:
            outline = [point(0, 0), point(1, 0), point(1, 0.77), point(0.42, 0.77),
                       point(0.23, 1), point(0.23, 0.77), point(0, 0.77)]
        case .blockArrow:
            outline = [point(0, 0.29), point(0.55, 0.29), point(0.55, 0), point(1, 0.5),
                       point(0.55, 1), point(0.55, 0.71), point(0, 0.71)]
        default:
            return []
        }
        return outline + outline.prefix(1)
    }

    var icon: NSImage {
        let image = NSImage(size: CGSize(width: 24, height: 24), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let start = self.directional ? CGPoint(x: 4, y: 20) : CGPoint(x: 4, y: 4)
            let end = self.directional ? CGPoint(x: 20, y: 4) : CGPoint(x: 20, y: 20)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.7)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addLines(between: self.points(from: start, to: end))
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = title
        return image
    }
}
