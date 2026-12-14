import Cocoa

/// Apple Liquid Glass 设计系统（面向 macOS 26+ 原生 `NSGlassEffectView` / `.glass` 控件，
/// 同时对 macOS 13–25 与离线截图渲染保持通透一致的磨砂玻璃观感）。
@MainActor
enum GlassTheme {
    static func isDark(_ appearance: NSAppearance?) -> Bool {
        appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func windowTint(dark: Bool) -> NSColor {
        dark
            ? NSColor(calibratedWhite: 0.10, alpha: 0.28)
            : NSColor(calibratedRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.42)
    }

    static func sidebarTint(dark: Bool) -> NSColor {
        dark
            ? NSColor(calibratedWhite: 0.12, alpha: 0.34)
            : NSColor(calibratedWhite: 0.98, alpha: 0.46)
    }

    static func cardFill(dark: Bool, selected: Bool = false) -> NSColor {
        if selected {
            return dark
                ? NSColor.controlAccentColor.withAlphaComponent(0.18)
                : NSColor(calibratedRed: 0.93, green: 0.97, blue: 1.0, alpha: 0.88)
        }
        return dark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.085)
            : NSColor(calibratedWhite: 1.0, alpha: 0.76)
    }

    static func cardBorder(dark: Bool, selected: Bool = false) -> NSColor {
        if selected {
            return NSColor.controlAccentColor.withAlphaComponent(dark ? 0.65 : 0.55)
        }
        return dark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.14)
            : NSColor(calibratedWhite: 0.0, alpha: 0.075)
    }

    static func specularRim(dark: Bool) -> NSColor {
        dark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.16)
            : NSColor(calibratedWhite: 1.0, alpha: 0.88)
    }

    static func insetFill(dark: Bool) -> NSColor {
        dark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.055)
            : NSColor(calibratedWhite: 0.0, alpha: 0.038)
    }

    static func dividerColor(dark: Bool) -> NSColor {
        dark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.085)
            : NSColor(calibratedWhite: 0.0, alpha: 0.065)
    }

    static func batteryColor(percent: Int?, charging: Bool, stale: Bool) -> NSColor {
        guard let percent else { return .tertiaryLabelColor }
        if stale { return .secondaryLabelColor }
        if charging { return .systemBlue }
        if percent <= 15 { return .systemRed }
        if percent <= 30 { return .systemOrange }
        return .systemGreen
    }
}

/// 顶向下坐标翻转视图，便于滚动区域始终从顶部开始排版。
final class GlassFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// 窗口级透明玻璃底板：底层 `NSVisualEffectView` 实时模糊桌面背景，
/// 叠加柔和通透色调，确保浅色/深色模式下既有玻璃通透感又具备清晰对比度。
final class GlassWindowBackgroundView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintLayer = CALayer()
    private let material: NSVisualEffectView.Material

    init(material: NSVisualEffectView.Material = .underWindowBackground) {
        self.material = material
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false

        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.material = material
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        layer?.addSublayer(tintLayer)
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    private func updateTint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = GlassTheme.isDark(effectiveAppearance)
            let base = (material == .sidebar)
                ? GlassTheme.sidebarTint(dark: dark)
                : GlassTheme.windowTint(dark: dark)
            tintLayer.backgroundColor = base.cgColor
        }
    }
}

/// 浮动液态玻璃容器：在 macOS 26+ 使用原生 `NSGlassEffectView` 提供折射与高光，
/// 在较早系统或无玻璃环境自动退化为磨砂胶囊/圆角玻璃。
final class GlassChromeContainer: NSView {
    let contentContainer = NSView()
    private let cornerRadius: CGFloat
    private let styleIsClear: Bool
    private var glassHost: NSView?

    init(cornerRadius: CGFloat = 16, clear: Bool = false) {
        self.cornerRadius = cornerRadius
        self.styleIsClear = clear
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous

        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.cornerRadius = cornerRadius
            glass.style = clear ? .clear : .regular
            glass.contentView = contentContainer
            addSubview(glass)
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: trailingAnchor),
                glass.topAnchor.constraint(equalTo: topAnchor),
                glass.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
            glassHost = glass
        } else {
            let fx = NSVisualEffectView()
            fx.translatesAutoresizingMaskIntoConstraints = false
            fx.material = .popover
            fx.blendingMode = .withinWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = cornerRadius
            fx.layer?.cornerCurve = .continuous
            fx.layer?.masksToBounds = true
            addSubview(fx)
            fx.addSubview(contentContainer)
            NSLayoutConstraint.activate([
                fx.leadingAnchor.constraint(equalTo: leadingAnchor),
                fx.trailingAnchor.constraint(equalTo: trailingAnchor),
                fx.topAnchor.constraint(equalTo: topAnchor),
                fx.bottomAnchor.constraint(equalTo: bottomAnchor),
                contentContainer.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
                contentContainer.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
                contentContainer.topAnchor.constraint(equalTo: fx.topAnchor),
                contentContainer.bottomAnchor.constraint(equalTo: fx.bottomAnchor)
            ])
            glassHost = fx
        }
        updateChrome()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome()
    }

    private func updateChrome() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = GlassTheme.isDark(effectiveAppearance)
            if #available(macOS 26.0, *) {
                layer?.backgroundColor = NSColor.clear.cgColor
                layer?.borderWidth = 0
            } else {
                layer?.backgroundColor = GlassTheme.cardFill(dark: dark).cgColor
                layer?.borderWidth = 1
                layer?.borderColor = GlassTheme.cardBorder(dark: dark).cgColor
            }
        }
    }
}

/// 轻盈磨砂内容卡片：模拟 Apple macOS 26 仪表板与设置卡片，具备连续圆角、柔和内高光与微投影。
final class GlassCardView: NSView {
    enum Style {
        case elevated
        case inset
    }

    var isSelected: Bool {
        didSet { needsDisplay = true }
    }
    private let cardStyle: Style
    private let radius: CGFloat
    private let sheenLayer = CAGradientLayer()
    private let innerRimLayer = CALayer()

    init(style: Style = .elevated, cornerRadius: CGFloat = 16, selected: Bool = false) {
        self.cardStyle = style
        self.radius = cornerRadius
        self.isSelected = selected
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous

        sheenLayer.cornerRadius = cornerRadius
        sheenLayer.cornerCurve = .continuous
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer?.addSublayer(sheenLayer)

        innerRimLayer.cornerRadius = max(0, cornerRadius - 0.5)
        innerRimLayer.cornerCurve = .continuous
        innerRimLayer.borderWidth = 0.75
        layer?.addSublayer(innerRimLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheenLayer.frame = bounds
        innerRimLayer.frame = bounds.insetBy(dx: 0.75, dy: 0.75)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = GlassTheme.isDark(effectiveAppearance)
            layer?.cornerRadius = radius
            layer?.cornerCurve = .continuous

            switch cardStyle {
            case .elevated:
                layer?.backgroundColor = GlassTheme.cardFill(dark: dark, selected: isSelected).cgColor
                layer?.borderWidth = isSelected ? 1.25 : 0.75
                layer?.borderColor = GlassTheme.cardBorder(dark: dark, selected: isSelected).cgColor
                layer?.shadowColor = NSColor.black.cgColor
                layer?.shadowOpacity = dark ? 0.24 : 0.055
                layer?.shadowRadius = dark ? 12 : 10
                layer?.shadowOffset = CGSize(width: 0, height: -2)
                let topAlpha: CGFloat = dark ? 0.075 : 0.42
                sheenLayer.colors = [
                    NSColor.white.withAlphaComponent(topAlpha).cgColor,
                    NSColor.white.withAlphaComponent(0.0).cgColor
                ]
                innerRimLayer.borderColor = GlassTheme.specularRim(dark: dark)
                    .withAlphaComponent(dark ? 0.14 : 0.72).cgColor
                innerRimLayer.isHidden = false
                sheenLayer.isHidden = false
            case .inset:
                layer?.backgroundColor = GlassTheme.insetFill(dark: dark).cgColor
                layer?.borderWidth = 0.75
                layer?.borderColor = GlassTheme.dividerColor(dark: dark).cgColor
                layer?.shadowOpacity = 0
                sheenLayer.isHidden = true
                innerRimLayer.isHidden = true
            }
        }
    }
}

/// 1px 柔和分隔线（支持水平或垂直方向）。
final class GlassDividerView: NSView {
    init(axis: NSUserInterfaceLayoutOrientation = .horizontal) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        switch axis {
        case .horizontal:
            heightAnchor.constraint(equalToConstant: 1).isActive = true
        case .vertical:
            widthAnchor.constraint(equalToConstant: 1).isActive = true
        @unknown default:
            heightAnchor.constraint(equalToConstant: 1).isActive = true
        }
    }

    override convenience init(frame frameRect: NSRect) {
        self.init(axis: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var wantsUpdateLayer: Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = GlassTheme.dividerColor(dark: GlassTheme.isDark(effectiveAppearance)).cgColor
        }
    }
}

/// Apple 风格胶囊开关控件（继承 `NSButton` 以保持无障碍与自动化测试完全兼容）。
/// 整行可点击：左侧展示标题与可选副标题，右侧绘制顺滑液态玻璃胶囊拨片。
final class GlassSwitchControl: NSButton {
    var subtitle: String? {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    var compact: Bool = false {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    private var isHovered = false
    private var isPressed = false
    private var tracking: NSTrackingArea?

    convenience init(title: String, subtitle: String? = nil, on: Bool, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.subtitle = subtitle
        self.state = on ? .on : .off
        self.target = target
        self.action = action
        self.setButtonType(.switch)
        self.isBordered = false
        self.focusRingType = .none
        self.translatesAutoresizingMaskIntoConstraints = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let start = convert(event.locationInWindow, from: nil)
        guard bounds.contains(start) else { return }
        var inside = true
        isPressed = true
        needsDisplay = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = convert(next.locationInWindow, from: nil)
            inside = bounds.contains(p)
            if isPressed != inside {
                isPressed = inside
                needsDisplay = true
            }
            if next.type == .leftMouseUp { break }
        }
        isPressed = false
        if inside {
            state = (state == .on) ? .off : .on
            needsDisplay = true
            if let action {
                NSApp.sendAction(action, to: target, from: self)
            }
        } else {
            needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize {
        if compact {
            return NSSize(width: 38, height: 22)
        }
        let h: CGFloat = (subtitle?.isEmpty == false) ? 40 : 28
        return NSSize(width: NSView.noIntrinsicMetric, height: h)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = GlassTheme.isDark(effectiveAppearance)
        let isOn = state == .on
        let switchW: CGFloat = 36
        let switchH: CGFloat = 20
        let switchX = compact ? (bounds.width - switchW) / 2 : (bounds.width - switchW)
        let switchY = (bounds.height - switchH) / 2
        let trackRect = NSRect(x: switchX, y: switchY, width: switchW, height: switchH)

        if !compact {
            let textMaxW = max(10, switchX - 12)
            let titleFont = NSFont.systemFont(ofSize: 13, weight: .regular)
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor
            ]
            let titleStr = NSAttributedString(string: title, attributes: titleAttrs)
            let titleSize = titleStr.size()

            if let subtitle, !subtitle.isEmpty {
                let subFont = NSFont.systemFont(ofSize: 11, weight: .regular)
                let subAttrs: [NSAttributedString.Key: Any] = [
                    .font: subFont,
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let subStr = NSAttributedString(string: subtitle, attributes: subAttrs)
                let subSize = subStr.size()
                let totalH = titleSize.height + 2 + subSize.height
                let startY = (bounds.height - totalH) / 2
                let titleY = isFlipped ? startY : (bounds.height - startY - titleSize.height)
                let subY = isFlipped ? (startY + titleSize.height + 2) : startY
                titleStr.draw(in: NSRect(x: 0, y: titleY, width: textMaxW, height: titleSize.height))
                subStr.draw(in: NSRect(x: 0, y: subY, width: textMaxW, height: subSize.height))
            } else {
                let titleY = (bounds.height - titleSize.height) / 2
                titleStr.draw(in: NSRect(x: 0, y: titleY, width: textMaxW, height: titleSize.height))
            }
        }

        // 胶囊轨道
        let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: switchH / 2, yRadius: switchH / 2)
        let trackFill: NSColor
        if isOn {
            trackFill = isEnabled
                ? NSColor.controlAccentColor.withAlphaComponent(isHovered ? 0.92 : 1.0)
                : NSColor.controlAccentColor.withAlphaComponent(0.45)
        } else {
            trackFill = dark
                ? NSColor.white.withAlphaComponent(isHovered ? 0.22 : 0.16)
                : NSColor.black.withAlphaComponent(isHovered ? 0.17 : 0.12)
        }
        trackFill.setFill()
        trackPath.fill()

        // 玻璃细边高光
        let rim = dark
            ? NSColor.white.withAlphaComponent(isOn ? 0.22 : 0.14)
            : NSColor.white.withAlphaComponent(isOn ? 0.35 : 0.65)
        rim.setStroke()
        trackPath.lineWidth = 0.75
        trackPath.stroke()

        // 圆形玻璃拨钮
        let knobD = switchH - 4
        let stretch: CGFloat = isPressed ? 3 : 0
        let knobW = knobD + stretch
        let knobX = isOn ? (trackRect.maxX - knobW - 2) : (trackRect.minX + 2)
        let knobRect = NSRect(x: knobX, y: trackRect.minY + 2, width: knobW, height: knobD)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.38 : 0.20)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: knobRect, xRadius: knobD / 2, yRadius: knobD / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 液态玻璃胶囊按钮（支持标准磨砂、主色强调、细巧紧凑三种样式，兼容 `NSButton` 测试查找）。
final class GlassPillButton: NSButton {
    enum Tone {
        case glass
        case accent
        case subtle
        case danger
    }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }
    override var title: String {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    var tone: Tone {
        didSet { needsDisplay = true }
    }
    var symbolName: String? {
        didSet { updateSymbol(); invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    var symbolOnTrailing: Bool = false {
        didSet { needsDisplay = true }
    }
    var horizontalPadding: CGFloat = 12
    var fixedHeight: CGFloat = 28
    var isCircular: Bool = false {
        didSet { needsDisplay = true }
    }

    private var isHovered = false
    private var isPressed = false
    private var tracking: NSTrackingArea?

    convenience init(title: String, symbol: String? = nil, tone: Tone = .glass,
                     height: CGFloat = 28, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.tone = tone
        self.fixedHeight = height
        self.symbolName = symbol
        self.target = target
        self.action = action
        self.isBordered = false
        self.focusRingType = .none
        self.font = .systemFont(ofSize: height <= 24 ? 11.5 : 12.5, weight: .medium)
        self.translatesAutoresizingMaskIntoConstraints = false
        self.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        self.setContentHuggingPriority(.required, for: .vertical)
        self.updateSymbol()
    }

    override init(frame frameRect: NSRect) {
        self.tone = .glass
        super.init(frame: frameRect)
        self.isBordered = false
        self.focusRingType = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateSymbol() {
        if let symbolName, let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: fixedHeight <= 24 ? 11 : 12.5, weight: .medium)
            image = img.withSymbolConfiguration(cfg)
            image?.isTemplate = true
        } else {
            image = nil
        }
    }

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override var intrinsicContentSize: NSSize {
        if isCircular {
            return NSSize(width: fixedHeight, height: fixedHeight)
        }
        let f = font ?? .systemFont(ofSize: 12.5, weight: .medium)
        let titleW = title.isEmpty ? 0 : ceil((title as NSString).size(withAttributes: [.font: f]).width)
        let iconW: CGFloat = image != nil ? (fixedHeight <= 24 ? 13 : 15) : 0
        let gap: CGFloat = (image != nil && !title.isEmpty) ? 5 : 0
        return NSSize(width: ceil(horizontalPadding * 2 + iconW + gap + titleW), height: fixedHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let start = convert(event.locationInWindow, from: nil)
        guard bounds.contains(start) else { return }
        var inside = true
        isPressed = true
        needsDisplay = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = convert(next.locationInWindow, from: nil)
            inside = bounds.contains(p)
            if isPressed != inside {
                isPressed = inside
                needsDisplay = true
            }
            if next.type == .leftMouseUp { break }
        }
        isPressed = false
        needsDisplay = true
        if inside, let action {
            NSApp.sendAction(action, to: target, from: self)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = GlassTheme.isDark(effectiveAppearance)
        let pressed = isPressed || (cell?.isHighlighted == true)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = isCircular ? min(rect.width, rect.height) / 2 : rect.height / 2
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        let bg: NSColor
        let border: NSColor
        let fg: NSColor

        switch tone {
        case .accent:
            let alpha: CGFloat = !isEnabled ? 0.42 : (pressed ? 0.78 : (isHovered ? 0.92 : 0.88))
            bg = NSColor.controlAccentColor.withAlphaComponent(alpha)
            border = NSColor.white.withAlphaComponent(dark ? 0.25 : 0.42)
            fg = NSColor.white.withAlphaComponent(isEnabled ? 1.0 : 0.85)
        case .glass:
            if dark {
                let a: CGFloat = !isEnabled ? 0.05 : (pressed ? 0.20 : (isHovered ? 0.16 : 0.11))
                bg = NSColor.white.withAlphaComponent(a)
                border = NSColor.white.withAlphaComponent(isEnabled ? 0.18 : 0.09)
            } else {
                let a: CGFloat = !isEnabled ? 0.45 : (pressed ? 0.70 : (isHovered ? 0.96 : 0.84))
                bg = NSColor.white.withAlphaComponent(a)
                border = NSColor.black.withAlphaComponent(isEnabled ? 0.09 : 0.05)
            }
            fg = isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor
        case .subtle:
            if dark {
                let a: CGFloat = pressed ? 0.16 : (isHovered ? 0.11 : 0.06)
                bg = NSColor.white.withAlphaComponent(a)
                border = NSColor.white.withAlphaComponent(0.09)
            } else {
                let a: CGFloat = pressed ? 0.11 : (isHovered ? 0.075 : 0.045)
                bg = NSColor.black.withAlphaComponent(a)
                border = NSColor.black.withAlphaComponent(0.05)
            }
            fg = isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor
        case .danger:
            let a: CGFloat = pressed ? 0.24 : (isHovered ? 0.18 : 0.11)
            bg = NSColor.systemRed.withAlphaComponent(a)
            border = NSColor.systemRed.withAlphaComponent(0.28)
            fg = NSColor.systemRed
        }

        NSGraphicsContext.saveGraphicsState()
        if tone == .glass && !dark && isEnabled {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.055)
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
        }
        bg.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        border.setStroke()
        path.lineWidth = 0.85
        path.stroke()

        // 顶部柔和液态高光弧线
        if isEnabled {
            let highlightRect = rect.insetBy(dx: 1, dy: 1)
            let highlightPath = NSBezierPath(roundedRect: highlightRect,
                                             xRadius: max(1, radius - 1),
                                             yRadius: max(1, radius - 1))
            let topGrad = NSGradient(
                starting: NSColor.white.withAlphaComponent(tone == .accent ? 0.24 : (dark ? 0.10 : 0.55)),
                ending: NSColor.white.withAlphaComponent(0.0)
            )
            topGrad?.draw(in: highlightPath, angle: isFlipped ? 90 : -90)
        }

        // 绘制图标与文字
        let resolvedFG: NSColor = {
            if !isEnabled {
                return dark
                    ? NSColor(calibratedWhite: 1.0, alpha: 0.36)
                    : NSColor(calibratedWhite: 0.0, alpha: 0.34)
            }
            var resolved = fg
            effectiveAppearance.performAsCurrentDrawingAppearance {
                resolved = fg.usingColorSpace(.sRGB) ?? fg
            }
            return resolved
        }()
        let f = font ?? .systemFont(ofSize: 12.5, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: resolvedFG]
        let attrTitle = NSAttributedString(string: title, attributes: attrs)
        let titleSize = title.isEmpty ? .zero : attrTitle.size()
        let iconSize = image?.size ?? .zero
        let gap: CGFloat = (image != nil && !title.isEmpty) ? 5 : 0
        let totalW = iconSize.width + gap + titleSize.width
        var x = (bounds.width - totalW) / 2

        if symbolOnTrailing {
            if !title.isEmpty {
                let ty = (bounds.height - titleSize.height) / 2
                attrTitle.draw(at: NSPoint(x: x, y: ty))
                x += titleSize.width + gap
            }
            if let img = image {
                let tinted = tintedTemplateImage(img, color: resolvedFG)
                let iy = (bounds.height - iconSize.height) / 2
                tinted.draw(in: NSRect(x: x, y: iy, width: iconSize.width, height: iconSize.height))
            }
        } else {
            if let img = image {
                let tinted = tintedTemplateImage(img, color: resolvedFG)
                let iy = (bounds.height - iconSize.height) / 2
                tinted.draw(in: NSRect(x: x, y: iy, width: iconSize.width, height: iconSize.height))
                x += iconSize.width + gap
            }
            if !title.isEmpty {
                let ty = (bounds.height - titleSize.height) / 2
                attrTitle.draw(at: NSPoint(x: x, y: ty))
            }
        }
    }

    private func tintedTemplateImage(_ img: NSImage, color: NSColor) -> NSImage {
        let size = img.size
        guard size.width > 0, size.height > 0 else { return img }
        let out = NSImage(size: size, flipped: false) { rect in
            img.draw(in: rect)
            color.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        out.isTemplate = false
        return out
    }
}

/// 侧边栏导航胶囊按钮（参考 macOS 26 / AlDente 侧边栏风格）。
final class GlassSidebarItemButton: NSButton {
    var isSelectedItem: Bool = false {
        didSet { needsDisplay = true }
    }
    var symbolName: String
    var customIcon: NSImage?
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, symbol: String, customIcon: NSImage? = nil, target: AnyObject?, action: Selector?) {
        self.symbolName = symbol
        self.customIcon = customIcon
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        self.isBordered = false
        self.focusRingType = .none
        self.translatesAutoresizingMaskIntoConstraints = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let start = convert(event.locationInWindow, from: nil)
        guard bounds.contains(start) else { return }
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            inside = bounds.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp { break }
        }
        if inside, let action {
            NSApp.sendAction(action, to: target, from: self)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 32) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let dark = GlassTheme.isDark(effectiveAppearance)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)

        if isSelectedItem {
            let fill = dark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.black.withAlphaComponent(0.07)
            fill.setFill()
            path.fill()
            let stroke = dark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.white.withAlphaComponent(0.65)
            stroke.setStroke()
            path.lineWidth = 0.75
            path.stroke()
        } else if isHovered {
            let hoverFill = dark
                ? NSColor.white.withAlphaComponent(0.065)
                : NSColor.black.withAlphaComponent(0.038)
            hoverFill.setFill()
            path.fill()
        }

        let iconColor: NSColor = isSelectedItem ? .controlAccentColor : .secondaryLabelColor
        let textColor: NSColor = isSelectedItem ? .controlAccentColor : .labelColor

        let iconImage: NSImage? = customIcon ?? NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 13.5, weight: isSelectedItem ? .semibold : .regular))
        if let sym = iconImage {
            let size = sym.size
            let tinted = NSImage(size: size, flipped: false) { r in
                sym.draw(in: r)
                iconColor.setFill()
                r.fill(using: .sourceAtop)
                return true
            }
            let iconRect = NSRect(x: 10 + (18 - size.width) / 2,
                                  y: (bounds.height - size.height) / 2,
                                  width: size.width, height: size.height)
            tinted.draw(in: iconRect)
        }

        let font = NSFont.systemFont(ofSize: 13, weight: isSelectedItem ? .semibold : .regular)
        let attr = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: textColor])
        let tSize = attr.size()
        attr.draw(at: NSPoint(x: 34, y: (bounds.height - tSize.height) / 2))
    }
}

/// 胶囊状态徽章（如 `● 运行中` / `● 已连接` / `⚡ 充电中`）。
final class GlassBadgeView: NSView {
    private let dotLayer = CALayer()
    private let textField = NSTextField(labelWithString: "")
    private var tint: NSColor = .systemGreen
    private var showsDot: Bool = true
    private var leadingConstraint: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerCurve = .continuous

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.font = .systemFont(ofSize: 11, weight: .medium)
        addSubview(textField)
        layer?.addSublayer(dotLayer)

        let lead = textField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18)
        leadingConstraint = lead
        NSLayoutConstraint.activate([
            lead,
            textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            textField.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            textField.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, color: NSColor, showsDot: Bool = true) {
        self.tint = color
        self.showsDot = showsDot
        textField.stringValue = text
        dotLayer.isHidden = !showsDot
        leadingConstraint?.constant = showsDot ? 18 : 9
        needsLayout = true
        updateAppearance()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.height / 2
        dotLayer.frame = CGRect(x: 8, y: (bounds.height - 6) / 2, width: 6, height: 6)
        dotLayer.cornerRadius = 3
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = GlassTheme.isDark(effectiveAppearance)
            layer?.backgroundColor = tint.withAlphaComponent(dark ? 0.22 : 0.13).cgColor
            layer?.borderWidth = 0.75
            layer?.borderColor = tint.withAlphaComponent(dark ? 0.34 : 0.24).cgColor
            dotLayer.backgroundColor = tint.cgColor
            textField.textColor = dark ? tint.blended(withFraction: 0.25, of: .white) ?? tint : tint
        }
    }
}

/// 液态玻璃进度条 / 电量条（柔和渐变填充 + 顶缘高光）。
final class GlassProgressBar: NSView {
    var progress: Double = 0 {
        didSet { needsDisplay = true }
    }
    var fillColor: NSColor = .systemBlue {
        didSet { needsDisplay = true }
    }
    var barHeight: CGFloat = 7 {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }

    init(height: CGFloat = 7) {
        self.barHeight = height
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: barHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = GlassTheme.isDark(effectiveAppearance)
        let rect = NSRect(x: 0, y: (bounds.height - barHeight) / 2, width: bounds.width, height: barHeight)
        guard rect.width > 2 else { return }
        let radius = barHeight / 2
        let track = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        let trackBg = dark
            ? NSColor.white.withAlphaComponent(0.11)
            : NSColor.black.withAlphaComponent(0.065)
        trackBg.setFill()
        track.fill()

        let clamped = max(0, min(1, progress))
        if clamped > 0.001 {
            let fillW = max(barHeight, rect.width * CGFloat(clamped))
            let fillRect = NSRect(x: rect.minX, y: rect.minY, width: min(rect.width, fillW), height: barHeight)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
            let lighter = fillColor.blended(withFraction: 0.28, of: .white) ?? fillColor
            let grad = NSGradient(starting: lighter, ending: fillColor)
            grad?.draw(in: fillPath, angle: 0)

            // 玻璃顶缘微光
            let gloss = NSGradient(
                starting: NSColor.white.withAlphaComponent(0.35),
                ending: NSColor.white.withAlphaComponent(0.0)
            )
            gloss?.draw(in: fillPath, angle: isFlipped ? 90 : -90)
        }

        let rim = dark
            ? NSColor.white.withAlphaComponent(0.14)
            : NSColor.white.withAlphaComponent(0.70)
        rim.setStroke()
        track.lineWidth = 0.75
        track.stroke()
    }
}

/// 圆形磨砂图标徽章（用于设备卡片与窗口标识）。
final class GlassIconWell: NSView {
    private let imageView = NSImageView()
    private var tint: NSColor = .secondaryLabelColor
    private let diameter: CGFloat

    init(symbol: String, diameter: CGFloat = 38, tint: NSColor = .secondaryLabelColor) {
        self.diameter = diameter
        self.tint = tint
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = diameter / 2
        layer?.cornerCurve = .continuous

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyDown
        addSubview(imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: diameter * 0.52),
            imageView.heightAnchor.constraint(equalToConstant: diameter * 0.52)
        ])
        configure(symbol: symbol, tint: tint)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(symbol: String, tint: NSColor) {
        self.tint = tint
        let cfg = NSImage.SymbolConfiguration(pointSize: diameter * 0.44, weight: .medium)
        imageView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        imageView.contentTintColor = tint
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = GlassTheme.isDark(effectiveAppearance)
            let isAccent = tint != .secondaryLabelColor
            if isAccent {
                layer?.backgroundColor = tint.withAlphaComponent(dark ? 0.22 : 0.12).cgColor
                layer?.borderColor = tint.withAlphaComponent(dark ? 0.35 : 0.22).cgColor
            } else {
                layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.045)).cgColor
                layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.12) : NSColor.white.withAlphaComponent(0.75)).cgColor
            }
            layer?.borderWidth = 0.75
        }
    }
}

/// 便捷排版辅助函数。
@MainActor
enum GlassUI {
    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor, monoDigits: Bool = false) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = monoDigits
            ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
            : .systemFont(ofSize: size, weight: weight)
        f.textColor = color
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }

    static func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return v
    }

    static func hStack(_ views: [NSView], spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = spacing
        s.alignment = alignment
        return s
    }

    static func vStack(_ views: [NSView], spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.spacing = spacing
        s.alignment = alignment
        return s
    }

    /// 统一配置窗口为全尺寸透明玻璃样式（无硬分割线，支持拖拽背景移动）。
    static func applyGlassWindowStyle(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.titlebarSeparatorStyle = .none
    }
}
