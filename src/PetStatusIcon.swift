import Cocoa

/// LuckyPet 专属「极简鲸尾浪」矢量徽标（方案 C 无点版）：
/// 始终按 1:1 等比居中绘制，确保菜单栏、侧边栏与液态玻璃大徽章均饱满圆润、绝不压扁。
@MainActor
enum LuckyPetBrandMark {

    /// 归一化 [0, 100]×[0, 100] 坐标系下的极简鲸尾浪矢量路径（饱满圆润鲸尾双翼 + 柔和海浪弧）。
    static func whalePath(in rect: NSRect) -> NSBezierPath {
        let s = min(rect.width, rect.height)
        let ox = rect.midX - s / 2
        let oy = rect.midY - s / 2
        let u = s / 100.0
        // 去掉顶部两点后整体向上微调 +4 单位，达到最佳光学居中
        func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: ox + x * u, y: oy + (y + 4) * u)
        }

        let path = NSBezierPath()

        // 舒展圆润的鲸尾双翼
        path.move(to: pt(50, 59))
        // 左圆翼
        path.curve(to: pt(13, 68), controlPoint1: pt(39, 77), controlPoint2: pt(20, 79))
        path.curve(to: pt(14, 58), controlPoint1: pt(9, 65), controlPoint2: pt(10, 60))
        path.curve(to: pt(40, 48), controlPoint1: pt(22, 56), controlPoint2: pt(34, 55))
        // 饱满尾柱落入浪面
        path.curve(to: pt(36, 31), controlPoint1: pt(43, 42), controlPoint2: pt(41, 35))
        path.curve(to: pt(64, 31), controlPoint1: pt(44, 29), controlPoint2: pt(56, 29))
        path.curve(to: pt(60, 48), controlPoint1: pt(59, 35), controlPoint2: pt(57, 42))
        // 右圆翼（完美镜像）
        path.curve(to: pt(86, 58), controlPoint1: pt(66, 55), controlPoint2: pt(78, 56))
        path.curve(to: pt(87, 68), controlPoint1: pt(90, 60), controlPoint2: pt(91, 65))
        path.curve(to: pt(50, 59), controlPoint1: pt(80, 79), controlPoint2: pt(61, 77))
        path.close()

        // 下方柔和海浪胶囊弧
        let wave = NSBezierPath()
        wave.move(to: pt(15, 20))
        wave.curve(to: pt(50, 14), controlPoint1: pt(27, 15), controlPoint2: pt(39, 14))
        wave.curve(to: pt(85, 20), controlPoint1: pt(61, 14), controlPoint2: pt(73, 15))
        wave.curve(to: pt(85, 27), controlPoint1: pt(89, 22), controlPoint2: pt(89, 26))
        wave.curve(to: pt(50, 21), controlPoint1: pt(73, 22), controlPoint2: pt(61, 21))
        wave.curve(to: pt(15, 27), controlPoint1: pt(39, 21), controlPoint2: pt(27, 22))
        wave.curve(to: pt(15, 20), controlPoint1: pt(11, 26), controlPoint2: pt(11, 22))
        wave.close()
        path.append(wave)

        return path
    }

    /// 单色 1:1 等比矢量模板图（适用于菜单栏托盘图标与侧边栏导航）。
    static func templateImage(size: NSSize = NSSize(width: 18, height: 18),
                              color: NSColor = .black,
                              template: Bool = true) -> NSImage {
        let img = NSImage(size: size, flipped: false) { bounds in
            let inset = bounds.insetBy(dx: 0.5, dy: 0.5)
            let p = whalePath(in: inset)
            color.setFill()
            p.fill()
            return true
        }
        img.isTemplate = template
        return img
    }
}

/// Apple Liquid Glass 风格 LuckyPet 专属品牌图标徽章（圆角方玻璃 + 深海天蓝渐变 + 极简纯白鲸尾浪）。
final class LuckyPetBrandBadge: NSView {
    private let side: CGFloat

    init(size: CGFloat = 30) {
        self.side = size
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = rect.width * 0.285
        let bgPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        // 方案 C 湛蓝液态玻璃渐变底色
        let grad = NSGradient(colorsAndLocations:
            (NSColor(calibratedRed: 0.42, green: 0.70, blue: 1.00, alpha: 1.0), 0.0),
            (NSColor(calibratedRed: 0.21, green: 0.44, blue: 0.94, alpha: 1.0), 0.52),
            (NSColor(calibratedRed: 0.14, green: 0.25, blue: 0.74, alpha: 1.0), 1.0)
        )
        grad?.draw(in: bgPath, angle: -52)

        NSGraphicsContext.saveGraphicsState()
        bgPath.addClip()

        // 顶部柔和液态玻璃弧面反光
        let sheenRect = NSRect(x: rect.minX - rect.width * 0.18,
                               y: rect.minY + rect.height * 0.45,
                               width: rect.width * 1.36,
                               height: rect.height * 0.75)
        let sheenGrad = NSGradient(
            starting: NSColor.white.withAlphaComponent(dark ? 0.24 : 0.36),
            ending: NSColor.white.withAlphaComponent(0.0)
        )
        sheenGrad?.draw(in: NSBezierPath(ovalIn: sheenRect), angle: -90)

        // 底部柔和海底回光
        let bounceRect = NSRect(x: rect.minX + rect.width * 0.08,
                                y: rect.minY - rect.height * 0.22,
                                width: rect.width * 0.84,
                                height: rect.height * 0.44)
        let bounceGrad = NSGradient(
            starting: NSColor.white.withAlphaComponent(dark ? 0.12 : 0.18),
            ending: NSColor.white.withAlphaComponent(0.0)
        )
        bounceGrad?.draw(in: NSBezierPath(ovalIn: bounceRect), angle: 90)

        // 纯白极简鲸尾浪（1:1 饱满等比居中 + 细微玻璃阴影）
        let pad = rect.width * 0.13
        let symbolBox = rect.insetBy(dx: pad, dy: pad)
        let symbol = LuckyPetBrandMark.whalePath(in: symbolBox)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedRed: 0.04, green: 0.12, blue: 0.38, alpha: 0.28)
        shadow.shadowBlurRadius = max(1.5, side * 0.055)
        shadow.shadowOffset = NSSize(width: 0, height: -max(0.5, side * 0.025))
        shadow.set()
        NSColor.white.withAlphaComponent(0.98).setFill()
        symbol.fill()
        NSGraphicsContext.restoreGraphicsState()

        // 精细玻璃高光内描边
        let rim = NSColor.white.withAlphaComponent(dark ? 0.28 : 0.60)
        rim.setStroke()
        bgPath.lineWidth = 0.85
        bgPath.stroke()
    }
}

/// 同一菜单栏按钮中上下排列极简鲸尾浪图标和电量，整块区域仍使用系统原生菜单按钮。
@MainActor
enum PetStatusIcon {
    static let lowBatteryColor = NSColor(calibratedRed: 0.92, green: 0.22, blue: 0.20, alpha: 1)

    static func image(showBattery: Bool, reading: BatteryReading?, stale: Bool,
                      lowBattery: Bool = false) -> NSImage {
        let color = lowBattery ? lowBatteryColor : NSColor.black
        guard showBattery else {
            return LuckyPetBrandMark.templateImage(
                size: NSSize(width: 18, height: 18),
                color: color,
                template: !lowBattery
            )
        }

        let size = NSSize(width: 30, height: 22)
        let text = reading.map { "\($0.percent)%" } ?? "—"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        let symbol = LuckyPetBrandMark.templateImage(
            size: NSSize(width: 13, height: 13),
            color: color,
            template: !lowBattery
        )
        // 1:1 饱满鲸尾（13×13，绝不压扁）居中位于电量数字上方
        let image = NSImage(size: size, flipped: false) { _ in
            symbol.draw(in: NSRect(x: 8.5, y: 9.5, width: 13, height: 13),
                        from: .zero, operation: .sourceOver, fraction: 1)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: color.withAlphaComponent(stale ? 0.5 : 1)
            ]
            let title = NSAttributedString(string: text, attributes: attributes)
            title.draw(at: NSPoint(x: (size.width - title.size().width) / 2, y: -0.5))
            return true
        }
        image.isTemplate = !lowBattery
        return image
    }
}
