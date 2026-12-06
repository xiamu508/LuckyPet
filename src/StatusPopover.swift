import Cocoa

/// 菜单栏点击弹出的 Apple Liquid Glass 紧凑控制浮层：
/// 主视图保持轻盈精简，相似功能按组折叠（暂停时长、更多外设、桌宠控制），一键展开即用。
@MainActor
final class StatusPopoverController: NSObject {

    struct Snapshot {
        let reminderEnabled: Bool
        let isPaused: Bool
        let isInQuietHours: Bool
        let remainingSeconds: TimeInterval
        let intervalMinutes: Int
        let pausedRemaining: TimeInterval?
        let todayCount: Int
        let hidePet: Bool
        let petScale: Double
        let alwaysOnTop: Bool
        let showBatteryInMenuBar: Bool
        let selectedDeviceID: String
        let devices: [BatteryDevice]
        let isBatteryRefreshing: Bool
    }

    struct Actions {
        let onPat: () -> Void
        let onToggleVisible: () -> Void
        let onFireNow: () -> Void
        let onRestart: () -> Void
        let onPause: (Int) -> Void
        let onResume: () -> Void
        let onSelectScale: (Double) -> Void
        let onToggleAlwaysOnTop: () -> Void
        let onToggleShowBattery: () -> Void
        let onSelectDevice: (BatteryDevice) -> Void
        let onRefreshBattery: () -> Void
        let onManageBattery: () -> Void
        let onOpenSettings: () -> Void
        let onQuit: () -> Void
    }

    private var panel: StatusGlassPanel?
    private let actions: Actions
    private let snapshotProvider: () -> Snapshot

    private var liveTimer: Timer?
    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?

    // 折叠状态（默认精简压缩）
    private var pauseExpanded = false
    private var devicesExpanded = false
    private var petControlsExpanded = false

    // 动态控件引用
    private var statusBadge: GlassBadgeView?
    private var visibilityButton: GlassPillButton?
    private var countdownLabel: NSTextField?
    private var cycleSubtitleLabel: NSTextField?
    private var cycleProgressBar: GlassProgressBar?
    private var primaryReminderButton: GlassPillButton?
    private var pauseActionRow: NSStackView?
    private var pauseOptionsRow: NSStackView?

    private var batteryMenuToggleButton: GlassPillButton?
    private var batteryRefreshButton: GlassPillButton?
    private var deviceRowsStack: NSStackView?

    private var petSummaryLabel: NSTextField?
    private var petChevronButton: GlassPillButton?
    private var petBodyContainer: NSView?
    private var scaleButtons: [Int: GlassPillButton] = [:]
    private var alwaysOnTopSwitch: GlassSwitchControl?

    var isShown: Bool { panel?.isVisible == true }

    init(snapshotProvider: @escaping () -> Snapshot, actions: Actions) {
        self.snapshotProvider = snapshotProvider
        self.actions = actions
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if isShown { close() } else { show(relativeTo: button) }
    }

    func show(relativeTo button: NSStatusBarButton) {
        if panel == nil { buildPanel() }
        guard let panel else { return }
        refresh()
        position(panel: panel, relativeTo: button)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        startLiveUpdates()
        installDismissMonitors()
    }

    func close() {
        stopLiveUpdates()
        removeDismissMonitors()
        panel?.orderOut(nil)
    }

    func refresh() {
        guard panel != nil else { return }
        let snap = snapshotProvider()
        apply(snap)
        resizeToFit()
    }

    private func resizeToFit() {
        guard let panel, let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let targetW: CGFloat = 328
        let targetH = max(260, ceil(content.fittingSize.height))
        if abs(panel.frame.height - targetH) > 1 || abs(panel.frame.width - targetW) > 1 {
            let topY = panel.frame.maxY
            panel.setFrame(NSRect(x: panel.frame.minX, y: topY - targetH, width: targetW, height: targetH), display: true)
        }
    }

    /// 供自动化测试离线截图使用。
    func renderSnapshotImage(appearance: NSAppearance.Name) -> Data? {
        if panel == nil { buildPanel() }
        guard let panel, let content = panel.contentView else { return nil }
        refresh()
        panel.appearance = NSAppearance(named: appearance)
        content.layoutSubtreeIfNeeded()
        let h = max(260, ceil(content.fittingSize.height))
        panel.setContentSize(NSSize(width: 328, height: h))
        content.layoutSubtreeIfNeeded()
        guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return nil }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }

    // MARK: - 面板搭建

    private func buildPanel() {
        let p = StatusGlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: 328, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = false
        panel = p

        let shell = PopoverGlassShellView(cornerRadius: 22)
        shell.autoresizingMask = [.width, .height]
        p.contentView = shell

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        shell.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: shell.leadingAnchor, constant: 13),
            stack.trailingAnchor.constraint(equalTo: shell.trailingAnchor, constant: -13),
            stack.topAnchor.constraint(equalTo: shell.topAnchor, constant: 13),
            stack.bottomAnchor.constraint(equalTo: shell.bottomAnchor, constant: -13)
        ])

        stack.addArrangedSubview(buildHeaderBar())
        stack.addArrangedSubview(buildReminderCard())
        stack.addArrangedSubview(buildBatteryCard())
        stack.addArrangedSubview(buildCollapsiblePetCard())
        stack.addArrangedSubview(buildFooterBar())

        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func buildHeaderBar() -> NSView {
        let icon = LuckyPetBrandBadge(size: 28)
        let title = GlassUI.label("LuckyPet", size: 14, weight: .semibold)
        let badge = GlassBadgeView()
        badge.configure(text: "运行中", color: .systemGreen, showsDot: true)
        statusBadge = badge

        let patBtn = GlassPillButton(title: "", symbol: "hand.tap", tone: .glass, height: 28,
                                     target: self, action: #selector(handlePat))
        patBtn.isCircular = true
        patBtn.toolTip = "摸摸头"
        patBtn.widthAnchor.constraint(equalToConstant: 28).isActive = true
        patBtn.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let visBtn = GlassPillButton(title: "", symbol: "eye", tone: .glass, height: 28,
                                     target: self, action: #selector(handleToggleVisible))
        visBtn.isCircular = true
        visBtn.toolTip = "隐藏桌宠"
        visBtn.widthAnchor.constraint(equalToConstant: 28).isActive = true
        visBtn.heightAnchor.constraint(equalToConstant: 28).isActive = true
        visibilityButton = visBtn

        return GlassUI.hStack([icon, title, badge, GlassUI.spacer(), patBtn, visBtn], spacing: 6)
    }

    private func buildReminderCard() -> NSView {
        let card = GlassCardView(style: .elevated, cornerRadius: 15)
        card.translatesAutoresizingMaskIntoConstraints = false

        let countdown = GlassUI.label("45:00", size: 21, weight: .semibold, monoDigits: true)
        countdownLabel = countdown
        let sub = GlassUI.label("今日 0 次 · 每 45 分钟", size: 11, color: .secondaryLabelColor)
        cycleSubtitleLabel = sub

        let primary = GlassPillButton(title: "立即提醒", symbol: "bell.fill", tone: .accent,
                                      height: 26, target: self, action: #selector(handlePrimaryReminder))
        primaryReminderButton = primary

        let topRow = GlassUI.hStack([
            GlassUI.vStack([countdown, sub], spacing: 1),
            GlassUI.spacer(),
            primary
        ], spacing: 8, alignment: .centerY)

        let bar = GlassProgressBar(height: 9)
        bar.fillColor = NSColor(calibratedRed: 0.22, green: 0.65, blue: 0.99, alpha: 1.0)
        bar.progress = 0.25
        cycleProgressBar = bar

        let actionRow = NSStackView()
        actionRow.orientation = .horizontal
        actionRow.spacing = 6
        actionRow.alignment = .centerY
        pauseActionRow = actionRow

        let optionsRow = NSStackView()
        optionsRow.orientation = .horizontal
        optionsRow.distribution = .fillEqually
        optionsRow.spacing = 5
        optionsRow.isHidden = true
        for (title, mins) in [("15 分钟", 15), ("30 分钟", 30), ("1 小时", 60), ("2 小时", 120)] {
            let b = GlassPillButton(title: title, tone: .subtle, height: 23,
                                    target: self, action: #selector(handlePause(_:)))
            b.horizontalPadding = 6
            b.tag = mins
            optionsRow.addArrangedSubview(b)
        }
        pauseOptionsRow = optionsRow

        let v = GlassUI.vStack([topRow, bar, actionRow, optionsRow], spacing: 8)
        v.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 13),
            v.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -13),
            v.topAnchor.constraint(equalTo: card.topAnchor, constant: 11),
            v.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11)
        ])
        for item in v.arrangedSubviews {
            item.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        }
        return card
    }

    private func buildBatteryCard() -> NSView {
        let card = GlassCardView(style: .elevated, cornerRadius: 15)
        card.translatesAutoresizingMaskIntoConstraints = false

        let headerTitle = GlassUI.label("设备与电量", size: 11.5, weight: .semibold, color: .secondaryLabelColor)
        let menuToggle = GlassPillButton(title: "菜单栏", tone: .subtle, height: 22,
                                         target: self, action: #selector(handleToggleBattery))
        menuToggle.horizontalPadding = 8
        batteryMenuToggleButton = menuToggle

        let refreshBtn = GlassPillButton(title: "", symbol: "arrow.clockwise", tone: .subtle, height: 22,
                                         target: self, action: #selector(handleRefreshBattery))
        refreshBtn.isCircular = true
        refreshBtn.toolTip = "刷新电量"
        refreshBtn.widthAnchor.constraint(equalToConstant: 22).isActive = true
        refreshBtn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        batteryRefreshButton = refreshBtn

        let manageBtn = GlassPillButton(title: "管理", symbol: "chevron.right", tone: .subtle, height: 22,
                                        target: self, action: #selector(handleManageBattery))
        manageBtn.symbolOnTrailing = true
        manageBtn.horizontalPadding = 8

        let header = GlassUI.hStack([headerTitle, GlassUI.spacer(), menuToggle, refreshBtn, manageBtn], spacing: 5)

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 6
        deviceRowsStack = rows

        let v = GlassUI.vStack([header, GlassDividerView(), rows], spacing: 8)
        v.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 13),
            v.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -13),
            v.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            v.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
        ])
        for item in v.arrangedSubviews {
            item.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        }
        return card
    }

    private func buildCollapsiblePetCard() -> NSView {
        let card = GlassCardView(style: .elevated, cornerRadius: 15)
        card.translatesAutoresizingMaskIntoConstraints = false

        let icon = GlassIconWell(symbol: "slider.horizontal.3", diameter: 24, tint: .secondaryLabelColor)
        let title = GlassUI.label("桌宠控制", size: 12.5, weight: .medium)
        let summary = GlassUI.label("70% · 置顶", size: 11, color: .secondaryLabelColor)
        petSummaryLabel = summary

        let chevron = GlassPillButton(title: "", symbol: "chevron.down", tone: .subtle, height: 22,
                                      target: self, action: #selector(handleTogglePetSection))
        chevron.isCircular = true
        chevron.widthAnchor.constraint(equalToConstant: 22).isActive = true
        chevron.heightAnchor.constraint(equalToConstant: 22).isActive = true
        petChevronButton = chevron

        let headerBtn = DisclosureHeaderRow(onClick: { [weak self] in self?.handleTogglePetSection() })
        let headerContent = GlassUI.hStack([icon, title, GlassUI.spacer(), summary, chevron], spacing: 7)
        headerContent.translatesAutoresizingMaskIntoConstraints = false
        headerBtn.addSubview(headerContent)
        NSLayoutConstraint.activate([
            headerContent.leadingAnchor.constraint(equalTo: headerBtn.leadingAnchor),
            headerContent.trailingAnchor.constraint(equalTo: headerBtn.trailingAnchor),
            headerContent.topAnchor.constraint(equalTo: headerBtn.topAnchor, constant: 1),
            headerContent.bottomAnchor.constraint(equalTo: headerBtn.bottomAnchor, constant: -1)
        ])

        scaleButtons.removeAll()
        var scaleRowViews: [NSView] = [GlassUI.label("大小", size: 12, color: .secondaryLabelColor), GlassUI.spacer()]
        for (label, pct) in [("小", 45), ("中", 55), ("大", 75), ("特大", 95)] {
            let b = GlassPillButton(title: label, tone: .glass, height: 23,
                                    target: self, action: #selector(handleSelectScale(_:)))
            b.horizontalPadding = 10
            b.tag = pct
            scaleButtons[pct] = b
            scaleRowViews.append(b)
        }
        let scaleRow = GlassUI.hStack(scaleRowViews, spacing: 5)

        let topSwitch = GlassSwitchControl(
            title: "始终置顶",
            on: true,
            target: self,
            action: #selector(handleToggleTop)
        )
        alwaysOnTopSwitch = topSwitch

        let bodyStack = GlassUI.vStack([GlassDividerView(), scaleRow, topSwitch], spacing: 8)
        bodyStack.isHidden = true
        for item in bodyStack.arrangedSubviews {
            item.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        }
        petBodyContainer = bodyStack

        let v = GlassUI.vStack([headerBtn, bodyStack], spacing: 8)
        v.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 13),
            v.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -13),
            v.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            v.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9)
        ])
        for item in v.arrangedSubviews {
            item.widthAnchor.constraint(equalTo: v.widthAnchor).isActive = true
        }
        return card
    }

    private func buildFooterBar() -> NSView {
        let settingsBtn = GlassPillButton(title: "设置", symbol: "gearshape", tone: .glass,
                                          height: 31, target: self, action: #selector(handleOpenSettings))
        let quitBtn = GlassPillButton(title: "退出", symbol: "power", tone: .glass,
                                      height: 31, target: self, action: #selector(handleQuit))
        let bar = NSStackView(views: [settingsBtn, quitBtn])
        bar.orientation = .horizontal
        bar.distribution = .fillEqually
        bar.spacing = 8
        return bar
    }

    // MARK: - 状态刷新

    private func apply(_ snap: Snapshot) {
        if !snap.reminderEnabled {
            statusBadge?.configure(text: "已关闭", color: .secondaryLabelColor, showsDot: true)
        } else if snap.isPaused {
            statusBadge?.configure(text: "已暂停", color: .systemOrange, showsDot: true)
        } else if snap.isInQuietHours {
            statusBadge?.configure(text: "免打扰", color: .systemIndigo, showsDot: true)
        } else {
            statusBadge?.configure(text: "运行中", color: .systemGreen, showsDot: true)
        }

        visibilityButton?.symbolName = snap.hidePet ? "eye.slash" : "eye"
        visibilityButton?.toolTip = snap.hidePet ? "显示桌宠" : "隐藏桌宠"
        visibilityButton?.tone = snap.hidePet ? .subtle : .glass

        let total = max(60.0, Double(snap.intervalMinutes) * 60.0)
        if !snap.reminderEnabled {
            countdownLabel?.stringValue = "已关闭"
            cycleProgressBar?.progress = 0
            cycleProgressBar?.fillColor = .secondaryLabelColor
        } else if snap.isPaused {
            let mins = Int((snap.pausedRemaining ?? 0) / 60) + 1
            countdownLabel?.stringValue = "暂停 \(mins)m"
            cycleProgressBar?.progress = 0.5
            cycleProgressBar?.fillColor = .systemOrange
        } else if snap.isInQuietHours {
            countdownLabel?.stringValue = "免打扰中"
            cycleProgressBar?.progress = 1.0
            cycleProgressBar?.fillColor = .systemIndigo
        } else {
            let s = max(0, Int(snap.remainingSeconds))
            countdownLabel?.stringValue = String(format: "%d:%02d", s / 60, s % 60)
            let elapsed = max(0, total - snap.remainingSeconds)
            cycleProgressBar?.progress = min(1.0, max(0.04, elapsed / total))
            cycleProgressBar?.fillColor = NSColor(calibratedRed: 0.22, green: 0.65, blue: 0.99, alpha: 1.0)
        }
        cycleSubtitleLabel?.stringValue = "今日 \(snap.todayCount) 次 · 每 \(snap.intervalMinutes) 分钟"

        primaryReminderButton?.title = snap.isPaused ? "恢复提醒" : "立即提醒"
        primaryReminderButton?.symbolName = snap.isPaused ? "play.fill" : "bell.fill"
        primaryReminderButton?.needsDisplay = true

        // 精简折叠式「重计 / 暂停 ▾」行
        if let row = pauseActionRow {
            for v in row.arrangedSubviews { row.removeArrangedSubview(v); v.removeFromSuperview() }
            let restartBtn = GlassPillButton(title: "重计", symbol: "arrow.counterclockwise", tone: .subtle,
                                             height: 22, target: self, action: #selector(handleRestart))
            restartBtn.horizontalPadding = 8
            row.addArrangedSubview(restartBtn)
            row.addArrangedSubview(GlassUI.spacer())
            if snap.isPaused {
                pauseExpanded = false
                let resumeBtn = GlassPillButton(title: "恢复提醒", tone: .glass, height: 22,
                                                target: self, action: #selector(handleResume))
                row.addArrangedSubview(resumeBtn)
            } else {
                let pauseToggle = GlassPillButton(
                    title: pauseExpanded ? "收起暂停" : "暂停提醒",
                    symbol: pauseExpanded ? "chevron.up" : "chevron.down",
                    tone: pauseExpanded ? .glass : .subtle,
                    height: 22,
                    target: self,
                    action: #selector(handleTogglePauseOptions)
                )
                pauseToggle.symbolOnTrailing = true
                pauseToggle.horizontalPadding = 8
                row.addArrangedSubview(pauseToggle)
            }
        }
        pauseOptionsRow?.isHidden = !pauseExpanded || snap.isPaused

        // 设备与电量（默认只展示主设备，其余折叠）
        batteryMenuToggleButton?.tone = snap.showBatteryInMenuBar ? .accent : .subtle
        batteryMenuToggleButton?.title = snap.showBatteryInMenuBar ? "菜单栏已开" : "菜单栏已关"
        batteryRefreshButton?.isEnabled = !snap.isBatteryRefreshing

        if let deviceRows = deviceRowsStack {
            for v in deviceRows.arrangedSubviews { deviceRows.removeArrangedSubview(v); v.removeFromSuperview() }
            let ordered = orderedDevices(snap.devices, selectedID: snap.selectedDeviceID)
            if ordered.isEmpty {
                deviceRows.addArrangedSubview(GlassUI.label("暂无已发现外设，点击「管理」扫描", size: 11.5, color: .secondaryLabelColor))
            } else {
                let limit = devicesExpanded ? min(ordered.count, 5) : 1
                for device in ordered.prefix(limit) {
                    let row = compactDeviceRow(device, selected: device.id == snap.selectedDeviceID)
                    deviceRows.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: deviceRows.widthAnchor).isActive = true
                }
                if ordered.count > 1 {
                    let extra = ordered.count - 1
                    let foldBtn = GlassPillButton(
                        title: devicesExpanded ? "收起其余设备" : "展开其余 \(extra) 台设备",
                        symbol: devicesExpanded ? "chevron.up" : "chevron.down",
                        tone: .subtle,
                        height: 22,
                        target: self,
                        action: #selector(handleToggleDevices)
                    )
                    foldBtn.symbolOnTrailing = true
                    let foldRow = GlassUI.hStack([foldBtn, GlassUI.spacer()], spacing: 6)
                    deviceRows.addArrangedSubview(foldRow)
                    foldRow.widthAnchor.constraint(equalTo: deviceRows.widthAnchor).isActive = true
                }
            }
        }

        // 桌宠折叠摘要与控件同步
        let pct = Int(round(snap.petScale * 100))
        let visText = snap.hidePet ? "已隐藏" : "\(pct)%"
        petSummaryLabel?.stringValue = "\(visText) · \(snap.alwaysOnTop ? "置顶" : "普通")"
        petChevronButton?.symbolName = petControlsExpanded ? "chevron.up" : "chevron.down"
        petBodyContainer?.isHidden = !petControlsExpanded

        for (tag, btn) in scaleButtons {
            btn.tone = abs(tag - pct) <= 5 ? .accent : .glass
        }
        alwaysOnTopSwitch?.state = snap.alwaysOnTop ? .on : .off
        alwaysOnTopSwitch?.needsDisplay = true
    }

    private func orderedDevices(_ devices: [BatteryDevice], selectedID: String) -> [BatteryDevice] {
        var result: [BatteryDevice] = []
        if let selected = devices.first(where: { $0.id == selectedID }) {
            result.append(selected)
        }
        for d in devices where d.id != selectedID {
            result.append(d)
        }
        return result
    }

    private func compactDeviceRow(_ device: BatteryDevice, selected: Bool) -> NSView {
        let isLow = device.connection == .connected && !device.isStale &&
            (device.reading.map { !$0.charging && $0.percent <= LowBatteryAlertTracker.defaultThreshold } ?? false)
        let color = GlassTheme.batteryColor(percent: device.reading?.percent,
                                            charging: device.reading?.charging ?? false,
                                            stale: device.isStale)
        let icon = GlassIconWell(symbol: device.symbol, diameter: 26,
                                 tint: isLow ? color : (selected ? .controlAccentColor : .secondaryLabelColor))

        let nameLabel = GlassUI.label(device.name, size: 12, weight: selected ? .semibold : .regular)
        nameLabel.lineBreakMode = .byTruncatingTail

        let pctText: String
        if let reading = device.reading {
            let prefix = reading.charging ? "⚡" : ""
            let suffix = device.isStale ? " 上次" : ""
            pctText = "\(prefix)\(reading.percent)%\(suffix)"
        } else if device.connection == .connected {
            pctText = "已连接"
        } else {
            pctText = "离线"
        }
        let pctLabel = GlassUI.label(pctText, size: 11.5, weight: .semibold,
                                     color: isLow ? color : (device.reading != nil ? .labelColor : .secondaryLabelColor),
                                     monoDigits: true)
        pctLabel.setContentHuggingPriority(.required, for: .horizontal)
        pctLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let topLine = GlassUI.hStack([nameLabel, GlassUI.spacer(), pctLabel], spacing: 6)

        let bar = GlassProgressBar(height: 5)
        bar.progress = device.reading.map { Double($0.percent) / 100.0 } ?? 0
        bar.fillColor = color

        let middle = GlassUI.vStack([topLine, bar], spacing: 4)
        topLine.widthAnchor.constraint(equalTo: middle.widthAnchor).isActive = true
        bar.widthAnchor.constraint(equalTo: middle.widthAnchor).isActive = true

        let row = ClickableGlassRow(device: device, onClick: { [weak self] dev in
            self?.actions.onSelectDevice(dev)
            self?.refresh()
        })
        let content = GlassUI.hStack([icon, middle], spacing: 9, alignment: .centerY)
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
            content.topAnchor.constraint(equalTo: row.topAnchor, constant: 4),
            content.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -4)
        ])
        return row
    }

    // MARK: - 定位与自动关闭

    private func position(panel: NSPanel, relativeTo button: NSStatusBarButton) {
        guard let btnWindow = button.window else { return }
        let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = btnWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = NSSize(width: 328, height: max(260, ceil(panel.contentView?.fittingSize.height ?? 320)))
        var x = btnRect.midX - size.width / 2
        x = max(visible.minX + 8, min(visible.maxX - size.width - 8, x))
        let y = btnRect.minY - size.height - 6
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
    }

    private func startLiveUpdates() {
        liveTimer?.invalidate()
        liveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func stopLiveUpdates() {
        liveTimer?.invalidate()
        liveTimer = nil
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                self?.close()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
    }

    // MARK: - 事件分发

    @objc private func handlePat() { actions.onPat(); close() }
    @objc private func handleToggleVisible() { actions.onToggleVisible(); refresh() }
    @objc private func handlePrimaryReminder() {
        if snapshotProvider().isPaused {
            actions.onResume()
            refresh()
        } else {
            actions.onFireNow()
            close()
        }
    }
    @objc private func handleRestart() { actions.onRestart(); refresh() }
    @objc private func handleTogglePauseOptions() { pauseExpanded.toggle(); refresh() }
    @objc private func handlePause(_ sender: NSButton) {
        pauseExpanded = false
        actions.onPause(sender.tag)
        refresh()
    }
    @objc private func handleResume() { actions.onResume(); refresh() }
    @objc private func handleToggleDevices() { devicesExpanded.toggle(); refresh() }
    @objc private func handleTogglePetSection() { petControlsExpanded.toggle(); refresh() }
    @objc private func handleSelectScale(_ sender: NSButton) {
        actions.onSelectScale(Double(sender.tag) / 100.0)
        refresh()
    }
    @objc private func handleToggleTop() { actions.onToggleAlwaysOnTop(); refresh() }
    @objc private func handleToggleBattery() { actions.onToggleShowBattery(); refresh() }
    @objc private func handleRefreshBattery() { actions.onRefreshBattery(); refresh() }
    @objc private func handleManageBattery() { close(); actions.onManageBattery() }
    @objc private func handleOpenSettings() { close(); actions.onOpenSettings() }
    @objc private func handleQuit() { close(); actions.onQuit() }
}

private final class StatusGlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class PopoverGlassShellView: NSView {
    private let radius: CGFloat
    private let effectView = NSVisualEffectView()
    private let tintLayer = CALayer()
    private let borderLayer = CALayer()

    init(cornerRadius: CGFloat) {
        self.radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.material = .popover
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
        borderLayer.cornerRadius = cornerRadius
        borderLayer.cornerCurve = .continuous
        borderLayer.borderWidth = 1.0
        layer?.addSublayer(borderLayer)
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = bounds
        borderLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    private func updateStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = GlassTheme.isDark(effectiveAppearance)
            tintLayer.backgroundColor = dark
                ? NSColor(calibratedWhite: 0.11, alpha: 0.36).cgColor
                : NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.45).cgColor
            borderLayer.borderColor = dark
                ? NSColor.white.withAlphaComponent(0.20).cgColor
                : NSColor.white.withAlphaComponent(0.86).cgColor
        }
    }
}

private final class DisclosureHeaderRow: NSView {
    private let onClick: () -> Void
    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}

private final class ClickableGlassRow: NSView {
    private let device: BatteryDevice
    private let onClick: (BatteryDevice) -> Void
    private var hovered = false
    private var tracking: NSTrackingArea?

    init(device: BatteryDevice, onClick: @escaping (BatteryDevice) -> Void) {
        self.device = device
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateBg() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateBg() }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick(device) }
    }

    private func updateBg() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = GlassTheme.isDark(effectiveAppearance)
            layer?.backgroundColor = hovered
                ? (dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.045)).cgColor
                : NSColor.clear.cgColor
        }
    }
}
