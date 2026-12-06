import Cocoa

/// Apple Liquid Glass 风格「设备与电量」面板：透明毛玻璃窗口 + 可视化电量进度条 + 胶囊状态徽章。
@MainActor
final class BatteryDevicesWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let monitor: DeviceBatteryMonitor
    private let selectDevice: (BatteryDevice) -> Void
    private let toggleEnabled: () -> Void
    private let toggleLowBatteryAlert: (() -> Void)?

    private var list: NSStackView?
    private var statusLabel: NSTextField?
    private var selectedBadge: GlassBadgeView?
    private var enabledButton: GlassSwitchControl?
    private var lowBatteryAlertButton: GlassSwitchControl?
    private var scanButton: GlassPillButton?
    private var refreshButton: GlassPillButton?
    private var offlineExpanded: Bool?

    init(monitor: DeviceBatteryMonitor, selectDevice: @escaping (BatteryDevice) -> Void,
         toggleEnabled: @escaping () -> Void,
         toggleLowBatteryAlert: (() -> Void)? = nil) {
        self.monitor = monitor
        self.selectDevice = selectDevice
        self.toggleEnabled = toggleEnabled
        self.toggleLowBatteryAlert = toggleLowBatteryAlert
    }

    func show() {
        if window == nil { buildWindow() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        monitor.setBrowsing(true)
        // 每次进入「设备与电量」界面时自动同步刷新一次所有设备电量
        monitor.refresh()
        update()
    }

    func windowWillClose(_ notification: Notification) { monitor.setBrowsing(false) }

    func update() {
        guard window?.isVisible == true, let list else { return }
        enabledButton?.state = monitor.isEnabled ? .on : .off
        enabledButton?.needsDisplay = true
        lowBatteryAlertButton?.state = monitor.lowBatteryAlertEnabled ? .on : .off
        lowBatteryAlertButton?.needsDisplay = true
        selectedBadge?.configure(text: "菜单栏：\(monitor.selectedDevice.name)",
                                 color: .controlAccentColor, showsDot: true)
        statusLabel?.stringValue = monitor.bluetooth.status
        scanButton?.title = monitor.bluetooth.isScanning ? "扫描中…" : "扫描附近"
        scanButton?.isEnabled = !monitor.bluetooth.isScanning
        scanButton?.needsDisplay = true
        refreshButton?.isEnabled = !monitor.bluetooth.isRefreshing && !monitor.mouse.isRefreshing && !monitor.keyboard.isRefreshing
        refreshButton?.needsDisplay = true

        for view in list.arrangedSubviews {
            list.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let selectedID = monitor.effectiveSelectedID
        let primaryDevices = monitor.devices.filter {
            $0.connection == .connected || $0.connection == .connecting || $0.id == selectedID || BatteryDevice.isDedicatedHID($0.id)
        }
        let offlineDevices = monitor.devices.filter { device in
            !primaryDevices.contains { $0.id == device.id }
        }

        for device in primaryDevices {
            let card = deviceCard(device)
            list.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }

        if !offlineDevices.isEmpty {
            let isExpanded = offlineExpanded ?? (offlineDevices.count <= 2)
            let toggleBtn = GlassPillButton(
                title: isExpanded ? "收起未连接设备（\(offlineDevices.count)）" : "未连接设备（\(offlineDevices.count)）",
                symbol: isExpanded ? "chevron.up" : "chevron.down",
                tone: .subtle,
                height: 26,
                target: self,
                action: #selector(toggleOfflineGroup)
            )
            toggleBtn.symbolOnTrailing = true
            let headerRow = GlassUI.hStack([toggleBtn, GlassUI.spacer()], spacing: 8)
            list.addArrangedSubview(headerRow)
            headerRow.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true

            if isExpanded {
                for device in offlineDevices {
                    let card = deviceCard(device)
                    list.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                }
            }
        }
    }

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 640),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "LuckyPet · 设备与电量"
        w.minSize = NSSize(width: 560, height: 460)
        w.maxSize = NSSize(width: 1000, height: 1200)
        w.isReleasedWhenClosed = false
        w.delegate = self
        GlassUI.applyGlassWindowStyle(w)
        w.center()
        window = w

        let surface = GlassWindowBackgroundView(material: .underWindowBackground)
        surface.autoresizingMask = [.width, .height]
        w.contentView = surface

        let root = NSStackView()
        root.orientation = .vertical
        root.distribution = .fill
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 22),
            root.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -22),
            root.topAnchor.constraint(equalTo: surface.topAnchor, constant: 34),
            root.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -18)
        ])

        // 顶部标题与液态玻璃操作胶囊栏
        let titleLabel = GlassUI.label("设备与电量", size: 21, weight: .semibold)
        let badge = GlassBadgeView()
        badge.configure(text: "菜单栏：\(monitor.selectedDevice.name)", color: .controlAccentColor, showsDot: true)
        selectedBadge = badge

        let refresh = GlassPillButton(title: "刷新", symbol: "arrow.clockwise", tone: .glass,
                                      height: 28, target: self, action: #selector(refresh))
        let scan = GlassPillButton(title: "扫描附近", symbol: "dot.radiowaves.left.and.right", tone: .glass,
                                   height: 28, target: self, action: #selector(scan))
        let btSettings = GlassPillButton(title: "蓝牙设置", symbol: "gearshape", tone: .glass,
                                         height: 28, target: self, action: #selector(openBluetooth))
        btSettings.toolTip = "打开系统蓝牙设置"
        refreshButton = refresh
        scanButton = scan

        let headerLeft = GlassUI.vStack([titleLabel, badge], spacing: 6)
        let actionCluster = GlassUI.hStack([refresh, scan, btSettings], spacing: 6)
        let headerRow = GlassUI.hStack([headerLeft, GlassUI.spacer(), actionCluster], spacing: 12, alignment: .centerY)
        root.addArrangedSubview(headerRow)

        // 顶部磨砂开关控制卡片
        let controlsCard = GlassCardView(style: .elevated, cornerRadius: 16)
        controlsCard.translatesAutoresizingMaskIntoConstraints = false
        let toggle = GlassSwitchControl(
            title: "菜单栏显示设备电量",
            subtitle: "在顶部菜单栏鱼形图标下方实时显示所选设备百分比",
            on: monitor.isEnabled,
            target: self,
            action: #selector(toggle)
        )
        enabledButton = toggle
        let lowAlert = GlassSwitchControl(
            title: "所有已连接设备电量 ≤30% 时通知",
            subtitle: "任一已连接外设电量偏低时触发桌宠气泡与系统通知",
            on: monitor.lowBatteryAlertEnabled,
            target: self,
            action: #selector(toggleLowAlert)
        )
        lowBatteryAlertButton = lowAlert

        let controlsStack = NSStackView(views: [toggle, GlassDividerView(), lowAlert])
        controlsStack.orientation = .vertical
        controlsStack.alignment = .leading
        controlsStack.spacing = 10
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        controlsCard.addSubview(controlsStack)
        NSLayoutConstraint.activate([
            controlsStack.leadingAnchor.constraint(equalTo: controlsCard.leadingAnchor, constant: 16),
            controlsStack.trailingAnchor.constraint(equalTo: controlsCard.trailingAnchor, constant: -16),
            controlsStack.topAnchor.constraint(equalTo: controlsCard.topAnchor, constant: 12),
            controlsStack.bottomAnchor.constraint(equalTo: controlsCard.bottomAnchor, constant: -12)
        ])
        for v in controlsStack.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: controlsStack.widthAnchor).isActive = true
        }
        root.addArrangedSubview(controlsCard)

        // 蓝牙状态小字行
        let status = GlassUI.label("", size: 11, color: .secondaryLabelColor)
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byWordWrapping
        statusLabel = status
        root.addArrangedSubview(status)

        // 滚动设备卡片列表
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let document = GlassFlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.distribution = .fill
        rows.alignment = .leading
        rows.spacing = 10
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        list = rows

        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 2),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -4),
            rows.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -6)
        ])
        root.addArrangedSubview(scroll)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true

        // 底部说明
        let hint = GlassUI.label("新耳机、键盘和手柄请先在系统蓝牙设置中配对。电量取决于设备支持；左右耳与充电盒会分别列出。",
                                 size: 11, color: .tertiaryLabelColor)
        hint.maximumNumberOfLines = 2
        hint.lineBreakMode = .byWordWrapping
        root.addArrangedSubview(hint)

        for view in root.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
    }

    private func deviceCard(_ device: BatteryDevice) -> NSView {
        let isSelected = device.id == monitor.effectiveSelectedID
        let card = GlassCardView(style: .elevated, cornerRadius: 16, selected: isSelected)
        card.translatesAutoresizingMaskIntoConstraints = false

        let isLowBattery = device.connection == .connected && !device.isStale &&
            (device.reading.map { !$0.charging && $0.percent <= LowBatteryAlertTracker.defaultThreshold } ?? false)
        let batteryTint = GlassTheme.batteryColor(
            percent: device.reading?.percent,
            charging: device.reading?.charging ?? false,
            stale: device.isStale
        )

        let iconTint: NSColor = isLowBattery ? batteryTint : (isSelected ? .controlAccentColor : .secondaryLabelColor)
        let iconWell = GlassIconWell(symbol: device.symbol, diameter: 42, tint: iconTint)

        // 中间信息列
        let details = NSStackView()
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 6
        details.translatesAutoresizingMaskIntoConstraints = false

        // 名称 + 状态胶囊
        let nameLabel = GlassUI.label(device.name, size: 14, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail

        let connBadge = GlassBadgeView()
        switch device.connection {
        case .connected:
            if device.reading?.charging == true {
                connBadge.configure(text: "充电中", color: .systemBlue, showsDot: true)
            } else if isLowBattery {
                connBadge.configure(text: "低电量", color: batteryTint, showsDot: true)
            } else {
                connBadge.configure(text: "已连接", color: .systemGreen, showsDot: true)
            }
        case .connecting:
            connBadge.configure(text: "连接中", color: .systemBlue, showsDot: true)
        case .nearby:
            connBadge.configure(text: "附近发现", color: .systemTeal, showsDot: true)
        case .disconnected:
            connBadge.configure(text: "未连接", color: .secondaryLabelColor, showsDot: true)
        }
        let titleRow = GlassUI.hStack([nameLabel, connBadge, GlassUI.spacer()], spacing: 8)
        details.addArrangedSubview(titleRow)

        // 电量条 + 百分比数字
        if let reading = device.reading {
            let bar = GlassProgressBar(height: 7)
            bar.progress = Double(reading.percent) / 100.0
            bar.fillColor = batteryTint
            bar.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let pctColor: NSColor = isLowBattery ? batteryTint : (device.isStale ? .secondaryLabelColor : .labelColor)
            let suffix = device.isStale ? "（上次）" : ""
            let pctLabel = GlassUI.label("\(reading.percent)%\(suffix)", size: 13, weight: .semibold,
                                         color: pctColor, monoDigits: true)
            pctLabel.setContentHuggingPriority(.required, for: .horizontal)
            pctLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

            let meterRow = GlassUI.hStack([bar, pctLabel], spacing: 10)
            details.addArrangedSubview(meterRow)
            meterRow.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true
        } else {
            let emptyText = device.connection == .connected ? "已连接 · 设备未上报电量" : device.detail
            details.addArrangedSubview(GlassUI.label(emptyText, size: 11.5, color: .secondaryLabelColor))
        }

        // 左右耳 / 充电盒多部件胶囊
        if !device.components.isEmpty {
            let compStack = NSStackView()
            compStack.orientation = .horizontal
            compStack.spacing = 6
            for comp in device.components {
                let chip = GlassBadgeView()
                chip.configure(text: comp, color: .secondaryLabelColor, showsDot: false)
                compStack.addArrangedSubview(chip)
            }
            compStack.addArrangedSubview(GlassUI.spacer())
            details.addArrangedSubview(compStack)
        }

        // 传输模式与更新时间
        let source = device.source ?? (
            BatteryDevice.isDedicatedHID(device.id) ? "有线 / 2.4G / 蓝牙" :
            device.id.hasPrefix("gc:") ? "系统手柄 · 本次连接" :
            device.id.hasPrefix("ble:") ? "低功耗蓝牙" : "已配对蓝牙"
        )
        var metaText = source
        if let reading = device.reading {
            metaText += " · 更新于 \(MouseBatteryMonitor.timeFormatter.string(from: reading.timestamp))"
        }
        let metaLabel = GlassUI.label(metaText, size: 10.5, color: .secondaryLabelColor)
        metaLabel.lineBreakMode = .byTruncatingTail
        details.addArrangedSubview(metaLabel)

        if let message = device.message {
            let msgLabel = GlassUI.label(message, size: 11, color: .secondaryLabelColor)
            msgLabel.lineBreakMode = .byWordWrapping
            msgLabel.maximumNumberOfLines = 2
            details.addArrangedSubview(msgLabel)
        }

        // 右侧胶囊操作列
        let actions = NSStackView()
        actions.orientation = .vertical
        actions.alignment = .trailing
        actions.spacing = 6
        actions.translatesAutoresizingMaskIntoConstraints = false

        let choose = GlassPillButton(
            title: isSelected ? "已选中" : "显示电量",
            symbol: isSelected ? "checkmark" : nil,
            tone: isSelected ? .accent : .glass,
            height: 26,
            target: self,
            action: #selector(choose(_:))
        )
        choose.identifier = NSUserInterfaceItemIdentifier(device.id)
        choose.isEnabled = !isSelected
        choose.widthAnchor.constraint(equalToConstant: 88).isActive = true
        actions.addArrangedSubview(choose)

        if device.id.hasPrefix("bt:") || device.id.hasPrefix("ble:") {
            let connect = GlassPillButton(
                title: device.connection == .connecting ? "连接中…" : "连接",
                tone: .subtle,
                height: 24,
                target: self,
                action: #selector(connect(_:))
            )
            connect.identifier = NSUserInterfaceItemIdentifier(device.id)
            connect.isEnabled = device.connection != .connected && device.connection != .connecting
            connect.widthAnchor.constraint(equalToConstant: 88).isActive = true
            actions.addArrangedSubview(connect)
        }

        // 直接使用 Auto Layout 三栏布局，确保右侧操作按钮始终贴齐卡片右缘且左侧文字绝不误截断。
        card.addSubview(iconWell)
        card.addSubview(details)
        card.addSubview(actions)

        NSLayoutConstraint.activate([
            iconWell.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            iconWell.centerYAnchor.constraint(equalTo: card.centerYAnchor),

            actions.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            actions.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            actions.widthAnchor.constraint(equalToConstant: 88),

            details.leadingAnchor.constraint(equalTo: iconWell.trailingAnchor, constant: 14),
            details.trailingAnchor.constraint(equalTo: actions.leadingAnchor, constant: -14),
            details.topAnchor.constraint(equalTo: card.topAnchor, constant: 13),
            details.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -13),

            card.heightAnchor.constraint(greaterThanOrEqualTo: actions.heightAnchor, constant: 24)
        ])

        for v in details.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true
        }

        return card
    }

    @objc private func choose(_ sender: NSButton) {
        guard let device = monitor.devices.first(where: { $0.id == sender.identifier?.rawValue }) else { return }
        selectDevice(device)
    }

    @objc private func connect(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { monitor.bluetooth.connect(id) }
    }

    @objc private func toggle() { toggleEnabled() }

    @objc private func toggleLowAlert() {
        if let toggleLowBatteryAlert {
            toggleLowBatteryAlert()
        } else {
            monitor.setLowBatteryAlertEnabled(!monitor.lowBatteryAlertEnabled)
        }
    }

    @objc private func refresh() { monitor.refresh() }
    @objc private func scan() { monitor.bluetooth.scan() }
    @objc private func toggleOfflineGroup() {
        let selectedID = monitor.effectiveSelectedID
        let offlineCount = monitor.devices.filter {
            !($0.connection == .connected || $0.connection == .connecting || $0.id == selectedID || BatteryDevice.isDedicatedHID($0.id))
        }.count
        let current = offlineExpanded ?? (offlineCount <= 2)
        offlineExpanded = !current
        update()
    }

    @objc private func openBluetooth() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }
}
