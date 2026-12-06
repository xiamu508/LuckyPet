import Cocoa
import CoreText

/// 气泡层：以角色头顶为锚点，视图尺寸始终与完整卡片一致。
/// 底层 `NSVisualEffectView` 提供实时毛玻璃背景，上层独立前景视图绘制液态高光边框与 Core Text 文本，
/// 确保文字始终严格位于毛玻璃图层之上且清晰可读。
final class BubbleOverlayView: NSView {

    private let backdropView = NSVisualEffectView()
    private let foregroundView = NSView()
    private let cardLayer = CALayer()
    private let sheenLayer = CAGradientLayer()
    private let textLayer = BubbleTextLayer()
    private let accent = NSColor(calibratedRed: 0.16, green: 0.56, blue: 0.98, alpha: 1.0)
    private var lastText: String?
    private var lastEmphasized = false
    private var lastWidth: CGFloat = 0
    private var cardHeight: CGFloat = 0

    static let padding: CGFloat = 13

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false

        backdropView.material = .popover
        backdropView.blendingMode = .behindWindow
        backdropView.state = .active
        backdropView.wantsLayer = true
        backdropView.layer?.cornerRadius = 16
        backdropView.layer?.cornerCurve = .continuous
        backdropView.layer?.masksToBounds = true
        backdropView.isHidden = true
        addSubview(backdropView)

        foregroundView.wantsLayer = true
        foregroundView.layer?.backgroundColor = NSColor.clear.cgColor
        foregroundView.layer?.masksToBounds = false
        foregroundView.isHidden = true
        addSubview(foregroundView)

        cardLayer.cornerRadius = 16
        cardLayer.cornerCurve = .continuous
        cardLayer.masksToBounds = false
        cardLayer.isHidden = true
        foregroundView.layer?.addSublayer(cardLayer)

        sheenLayer.cornerRadius = 16
        sheenLayer.cornerCurve = .continuous
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        cardLayer.addSublayer(sheenLayer)

        textLayer.needsDisplayOnBoundsChange = true
        cardLayer.addSublayer(textLayer)
        updateBackingScale()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackingScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let text = lastText, lastWidth > 0 {
            let prev = lastText
            lastText = nil
            _ = update(text: prev ?? text, emphasized: lastEmphasized, cardWidth: lastWidth)
        }
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = scale
        foregroundView.layer?.contentsScale = scale
        cardLayer.contentsScale = scale
        sheenLayer.contentsScale = scale
        textLayer.contentsScale = scale
        textLayer.setNeedsDisplay()
        CATransaction.commit()
    }

    /// 先按实际宽度测量全文，再让毛玻璃底板、高光卡片与文字层共享同一个尺寸和原点。
    @discardableResult
    func update(text: String, emphasized: Bool, cardWidth: CGFloat) -> CGFloat {
        if lastText == text, lastEmphasized == emphasized, lastWidth == cardWidth {
            return cardHeight
        }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let padding = Self.padding
        let font = NSFont.systemFont(ofSize: emphasized ? 13.5 : 12.5, weight: .medium)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        para.alignment = .left
        para.lineBreakMode = .byWordWrapping
        let textColor = dark
            ? NSColor(calibratedWhite: 0.97, alpha: 0.98)
            : NSColor(calibratedWhite: 0.09, alpha: 0.96)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: para
        ]
        let attr = NSAttributedString(string: text, attributes: attrs)
        let textW = max(1, cardWidth - padding * 2)
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: attr.length), nil,
            CGSize(width: textW, height: .greatestFiniteMagnitude), nil)
        // 多留两个点，避免中文回退字体及 Retina 像素取整切到首末行。
        let textH = ceil(measured.height) + 2
        let cardH = textH + padding * 2
        let cardRect = CGRect(x: 0, y: 0, width: cardWidth, height: cardH)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropView.isHidden = false
        backdropView.frame = cardRect

        foregroundView.isHidden = false
        foregroundView.frame = cardRect

        cardLayer.isHidden = false
        cardLayer.frame = cardRect
        if dark {
            cardLayer.backgroundColor = emphasized
                ? NSColor(calibratedRed: 0.12, green: 0.22, blue: 0.34, alpha: 0.42).cgColor
                : NSColor(calibratedWhite: 0.12, alpha: 0.36).cgColor
            cardLayer.borderWidth = emphasized ? 1.5 : 1.0
            cardLayer.borderColor = emphasized
                ? accent.withAlphaComponent(0.78).cgColor
                : NSColor.white.withAlphaComponent(0.24).cgColor
        } else {
            cardLayer.backgroundColor = emphasized
                ? NSColor(calibratedRed: 0.94, green: 0.98, blue: 1.0, alpha: 0.56).cgColor
                : NSColor(calibratedWhite: 1.0, alpha: 0.50).cgColor
            cardLayer.borderWidth = emphasized ? 1.5 : 1.0
            cardLayer.borderColor = emphasized
                ? accent.withAlphaComponent(0.72).cgColor
                : NSColor.white.withAlphaComponent(0.92).cgColor
        }
        cardLayer.shadowColor = NSColor.black.cgColor
        cardLayer.shadowOpacity = dark ? 0.34 : 0.14
        cardLayer.shadowRadius = 10
        cardLayer.shadowOffset = CGSize(width: 0, height: -2)

        sheenLayer.frame = cardRect
        sheenLayer.colors = [
            NSColor.white.withAlphaComponent(dark ? 0.10 : 0.42).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ]

        textLayer.frame = CGRect(x: padding, y: padding, width: textW, height: textH)
        textLayer.text = attr
        textLayer.setNeedsDisplay()
        CATransaction.commit()

        lastText = text
        lastEmphasized = emphasized
        lastWidth = cardWidth
        cardHeight = cardH
        return cardH
    }

    /// 同时检查卡片边界和 Core Text 实际能排入文字层的字符范围。
    var isTextFullyVisible: Bool {
        guard let attr = textLayer.text else { return false }
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let path = CGPath(rect: textLayer.bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attr.length), path, nil)
        let visible = CTFrameGetVisibleStringRange(frame)
        return bounds.contains(foregroundView.frame) && cardLayer.bounds.contains(textLayer.frame) &&
            visible.location + visible.length == attr.length
    }

    func renderPreview(in context: CGContext) {
        textLayer.displayIfNeeded()
        foregroundView.layer?.render(in: context)
    }

    func clear() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropView.isHidden = true
        foregroundView.isHidden = true
        cardLayer.isHidden = true
        textLayer.text = nil
        CATransaction.commit()
        lastText = nil
    }
}

/// 使用与测量相同的 Core Text 排版，确保中文行距和实际绘制的行数一致。
private final class BubbleTextLayer: CALayer {
    var text: NSAttributedString? {
        didSet { setNeedsDisplay() }
    }

    override func draw(in context: CGContext) {
        guard let text else { return }
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: text.length), path, nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
    }
}
