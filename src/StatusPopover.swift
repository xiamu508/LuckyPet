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
        let antigravityCLIAvailable: Bool
        let antigravityKeepLoginEnabled: Bool
        let antigravityTarget: AntigravitySwitchTarget
        let antigravityAccounts: [AntigravityAccount]
        let antigravityActiveAccount: AntigravityAccount?
        let antigravitySyncedSummary: String
        let antigravityHasLoggedOutTarget: Bool
        let antigravityIsBusy: Bool
        let antigravityBusyMessage: String?
        let antigravityStatusMessage: String?
        let antigravityErrorMessage: String?
        let antigravityAMGUIRunning: Bool
        let antigravityAppInstalled: Bool
        let antigravityIDEInstalled: Bool
        let geminiAppInstalled: Bool
        let geminiKeepLoginEnabled: Bool
        let geminiProfiles: [GeminiDesktopProfile]
        let geminiActiveProfile: GeminiDesktopProfile?
        let geminiNeedsRestore: Bool
        let geminiIsBusy: Bool
        let geminiBusyMessage: String?
        let geminiErrorMessage: String?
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
        let onLaunchAntigravity: (AntigravitySwitchTarget) -> Void
        let onSwitchAntigravityAccount: (AntigravityAccount) -> Void
        let onRestoreAntigravityLogin: () -> Void
        let onRefreshAntigravity: () -> Void
        let onLoginAntigravityAccount: () -> Void
        let onManageAntigravity: () -> Void
        let onLaunchGemini: () -> Void
        let onSwitchGeminiProfile: (String) -> Void
        let onRestoreGeminiSnapshot: () -> Void
        let onRefreshGemini: () -> Void
        let onCreateGeminiSlot: () -> Void
        let onManageGemini: () -> Void
        let onOpenSettings: () -> Void
        let onQuit: () -> Void
    }

    private var panel: StatusGlassPanel?
    private let actions: Actions
    private let snapshotProvider: () -> Snapshot

    private var liveTimer: Timer?
    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?

    private enum AccountTab {
        case antigravity
        case gemini
    }

    // 折叠状态（默认精简压缩）
    private var pauseExpanded = false
    private var activeAccountTab: AccountTab = .antigravity
    private var antigravityAccountsExpanded = false
    private var geminiProfilesExpanded = false
    private var devicesExpanded = false
    private var petControlsExpanded = false

    // 动态控件引用
    private var statusBadge: GlassBadgeView?
    private var patButton: GlassPillButton?
    private var visibilityButton: GlassPillButton?
    private var countdownLabel: NSTextField?
    private var cycleSubtitleLabel: NSTextField?
    private var cycleProgressBar: GlassProgressBar?
    private var primaryReminderButton: GlassPillButton?
    private var pauseActionRow: NSStackView?
    private var pauseOptionsRow: NSStackView?

    private var antigravityTabButton: GlassPillButton?
    private var geminiTabButton: GlassPillButton?
    private var antigravityStatusBadge: GlassBadgeView?
    private var antigravityRestoreButton: GlassPillButton?
    private var antigravityRefreshButton: GlassPillButton?
    private var antigravityRowsStack: NSStackView?

    private var batteryMenuToggleButton: GlassPillButton?
    private var batteryRefreshButton: GlassPillButton?
    private var deviceRowsStack: NSStackView?

    private var petSummaryLabel: NSTextField?
    private var petChevronButton: GlassPillButton?
    private var petBodyContainer: NSView?
    private var petVisibilityButton: GlassPillButton?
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
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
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
        stack.addArrangedSubview(buildAntigravityCard())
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

        let patBtn = GlassPillButton(title: "", symbol: "hand.tap", tone: .glass, height: 26,
                                     target: self, action: #selector(handlePat))
        patBtn.isCircular = true
        patBtn.toolTip = "摸摸头"
        patBtn.widthAnchor.constraint(equalToConstant: 26).isActive = true
        patBtn.heightAnchor.constraint(equalToConstant: 26).isActive = true
        patButton = patBtn

        let visBtn = GlassPillButton(title: "隐藏桌宠", symbol: "eye.slash", tone: .glass, height: 26,
                                     target: self, action: #selector(handleToggleVisible))
        visBtn.horizontalPadding = 8
        visBtn.font = .systemFont(ofSize: 11.5, weight: .medium)
        visBtn.toolTip = "点击隐藏桌宠"
        visBtn.setContentHuggingPriority(.required, for: .horizontal)
        visBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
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

    private func buildAntigravityCard() -> NSView {
        let card = GlassCardView(style: .elevated, cornerRadius: 15)
        card.translatesAutoresizingMaskIntoConstraints = false

        let agTab = GlassPillButton(title: "Antigravity", tone: .accent, height: 22,
                                    target: self, action: #selector(handleSelectAntigravityTab))
        agTab.horizontalPadding = 8
        antigravityTabButton = agTab

        let geminiTab = GlassPillButton(title: "Gemini", tone: .subtle, height: 22,
                                        target: self, action: #selector(handleSelectGeminiTab))
        geminiTab.horizontalPadding = 8
        geminiTabButton = geminiTab

        let refreshBtn = GlassPillButton(title: "", symbol: "arrow.clockwise", tone: .subtle, height: 22,
                                         target: self, action: #selector(handleRefreshActiveAccountTab))
        refreshBtn.isCircular = true
        refreshBtn.toolTip = "刷新当前平台账号状态"
        refreshBtn.widthAnchor.constraint(equalToConstant: 22).isActive = true
        refreshBtn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        antigravityRefreshButton = refreshBtn

        let manageBtn = GlassPillButton(title: "管理", symbol: "chevron.right", tone: .subtle, height: 22,
                                        target: self, action: #selector(handleManageActiveAccountTab))
        manageBtn.symbolOnTrailing = true
        manageBtn.horizontalPadding = 8

        let header = GlassUI.hStack([agTab, geminiTab, GlassUI.spacer(), refreshBtn, manageBtn], spacing: 5)

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 6
        antigravityRowsStack = rows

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

        let petVisBtn = GlassPillButton(title: "隐藏桌宠", symbol: "eye.slash", tone: .glass, height: 23,
                                        target: self, action: #selector(handleToggleVisible))
        petVisBtn.horizontalPadding = 9
        petVisBtn.toolTip = "点击隐藏桌宠"
        petVisibilityButton = petVisBtn
        let visibilityRow = GlassUI.hStack([
            GlassUI.label("桌宠显示", size: 12, color: .secondaryLabelColor),
            GlassUI.spacer(),
            petVisBtn
        ], spacing: 6)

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

        let bodyStack = GlassUI.vStack([GlassDividerView(), visibilityRow, scaleRow, topSwitch], spacing: 8)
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

        patButton?.isEnabled = !snap.hidePet
        visibilityButton?.title = snap.hidePet ? "显示桌宠" : "隐藏桌宠"
        visibilityButton?.symbolName = snap.hidePet ? "eye" : "eye.slash"
        visibilityButton?.toolTip = snap.hidePet ? "点击显示桌宠" : "点击隐藏桌宠"
        visibilityButton?.tone = snap.hidePet ? .accent : .glass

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

        // Antigravity 账号凭证保留与快捷切号（不查询额度、不驻留 AM 后台）
        applyAntigravitySection(snap)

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

        petVisibilityButton?.title = snap.hidePet ? "显示桌宠" : "隐藏桌宠"
        petVisibilityButton?.symbolName = snap.hidePet ? "eye" : "eye.slash"
        petVisibilityButton?.toolTip = snap.hidePet ? "点击显示桌宠" : "点击隐藏桌宠"
        petVisibilityButton?.tone = snap.hidePet ? .accent : .glass

        for (tag, btn) in scaleButtons {
            btn.tone = abs(tag - pct) <= 5 ? .accent : .glass
        }
        alwaysOnTopSwitch?.state = snap.alwaysOnTop ? .on : .off
        alwaysOnTopSwitch?.needsDisplay = true
    }

    private func applyAntigravitySection(_ snap: Snapshot) {
        antigravityTabButton?.tone = (activeAccountTab == .antigravity) ? .accent : .subtle
        geminiTabButton?.tone = (activeAccountTab == .gemini) ? .accent : .subtle

        if activeAccountTab == .gemini {
            applyGeminiTab(snap)
            return
        }

        antigravityRefreshButton?.isEnabled = snap.antigravityCLIAvailable && !snap.antigravityIsBusy
        antigravityRefreshButton?.toolTip = "刷新 Antigravity 账号状态（不查额度）"

        guard let rows = antigravityRowsStack else { return }
        for v in rows.arrangedSubviews { rows.removeArrangedSubview(v); v.removeFromSuperview() }

        if !snap.antigravityCLIAvailable {
            let hint = GlassUI.label("未检测到 am CLI，点「管理」指定路径或安装 Antigravity Manager",
                                     size: 11.5, color: .secondaryLabelColor)
            hint.maximumNumberOfLines = 2
            hint.lineBreakMode = .byWordWrapping
            rows.addArrangedSubview(hint)
            if snap.antigravityAppInstalled || snap.antigravityIDEInstalled {
                let launchRow = makeAntigravityLaunchBar(snap: snap, includeRestore: false, includeAdd: false)
                rows.addArrangedSubview(launchRow)
                launchRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
            return
        }

        let ordered = orderedAntigravityAccounts(snap.antigravityAccounts, active: snap.antigravityActiveAccount)
        if ordered.isEmpty {
            let emptyLabel = GlassUI.label(
                snap.antigravityIsBusy ? (snap.antigravityBusyMessage ?? "正在读取账号…") : "暂无已保存账号，点击下方直接登录",
                size: 11.5, color: .secondaryLabelColor
            )
            rows.addArrangedSubview(emptyLabel)
            var emptyActions: [NSView] = []
            if snap.antigravityAppInstalled {
                let openBtn = GlassPillButton(title: "启动 App", symbol: "play.fill",
                                              tone: .glass, height: 23,
                                              target: self, action: #selector(handleLaunchAntigravityApp))
                openBtn.horizontalPadding = 9
                openBtn.isEnabled = !snap.antigravityIsBusy
                emptyActions.append(openBtn)
            }
            let loginBtn = GlassPillButton(title: "添加账号", symbol: "person.badge.plus",
                                           tone: .accent, height: 23,
                                           target: self, action: #selector(handleLoginAntigravity))
            loginBtn.horizontalPadding = 9
            loginBtn.isEnabled = !snap.antigravityIsBusy
            emptyActions.append(loginBtn)
            emptyActions.append(GlassUI.spacer())
            let btnRow = GlassUI.hStack(emptyActions, spacing: 6)
            rows.addArrangedSubview(btnRow)
            btnRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        } else {
            let limit = antigravityAccountsExpanded ? min(ordered.count, 6) : 1
            for account in ordered.prefix(limit) {
                let isCurrent = account.id == snap.antigravityActiveAccount?.id
                let row = compactAntigravityAccountRow(
                    account,
                    isCurrent: isCurrent,
                    syncedSummary: isCurrent ? snap.antigravitySyncedSummary : nil,
                    disabledInteraction: snap.antigravityIsBusy || account.isUnavailable
                )
                rows.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }

            if ordered.count > 1 {
                let extra = ordered.count - 1
                let foldBtn = GlassPillButton(
                    title: antigravityAccountsExpanded ? "收起其余账号" : "快捷切号（其余 \(extra) 个）",
                    symbol: antigravityAccountsExpanded ? "chevron.up" : "chevron.down",
                    tone: antigravityAccountsExpanded ? .glass : .subtle,
                    height: 22,
                    target: self,
                    action: #selector(handleToggleAntigravityAccounts)
                )
                foldBtn.symbolOnTrailing = true
                foldBtn.horizontalPadding = 8
                let foldRow = GlassUI.hStack([foldBtn, GlassUI.spacer()], spacing: 6)
                rows.addArrangedSubview(foldRow)
                foldRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }

            let actionRow = makeAntigravityLaunchBar(snap: snap, includeRestore: true, includeAdd: true)
            rows.addArrangedSubview(actionRow)
            actionRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }

        if let busy = snap.antigravityBusyMessage, snap.antigravityIsBusy {
            let lbl = GlassUI.label(busy, size: 10.5, color: .systemBlue)
            lbl.lineBreakMode = .byTruncatingTail
            rows.addArrangedSubview(lbl)
        } else if let err = snap.antigravityErrorMessage, !err.isEmpty {
            let lbl = GlassUI.label(err, size: 10.5, color: .systemOrange)
            lbl.maximumNumberOfLines = 2
            lbl.lineBreakMode = .byWordWrapping
            rows.addArrangedSubview(lbl)
        } else if snap.antigravityAMGUIRunning {
            let lbl = GlassUI.label("提示：Antigravity Manager 界面正在后台运行，可在「管理」中一键停止",
                                    size: 10.5, color: .secondaryLabelColor)
            lbl.maximumNumberOfLines = 2
            lbl.lineBreakMode = .byWordWrapping
            rows.addArrangedSubview(lbl)
        }
    }

    private func applyGeminiTab(_ snap: Snapshot) {
        antigravityRefreshButton?.isEnabled = !snap.geminiIsBusy
        antigravityRefreshButton?.toolTip = "刷新 Gemini 槽位与快照状态"

        guard let rows = antigravityRowsStack else { return }
        for v in rows.arrangedSubviews { rows.removeArrangedSubview(v); v.removeFromSuperview() }

        let ordered = orderedGeminiProfiles(snap.geminiProfiles, active: snap.geminiActiveProfile)
        if ordered.isEmpty {
            let msg = snap.geminiAppInstalled
                ? "暂未发现已登录槽位，请先启动 Gemini 登录"
                : "未检测到 /Applications/Gemini.app"
            let emptyLabel = GlassUI.label(msg, size: 11.5, color: .secondaryLabelColor)
            emptyLabel.maximumNumberOfLines = 2
            emptyLabel.lineBreakMode = .byWordWrapping
            rows.addArrangedSubview(emptyLabel)
        } else {
            let limit = geminiProfilesExpanded ? min(ordered.count, 6) : 1
            for profile in ordered.prefix(limit) {
                let isCurrent = profile.alias == snap.geminiActiveProfile?.alias
                let row = compactGeminiProfileRow(
                    profile,
                    isCurrent: isCurrent,
                    disabledInteraction: snap.geminiIsBusy
                )
                rows.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }

            if ordered.count > 1 {
                let extra = ordered.count - 1
                let foldBtn = GlassPillButton(
                    title: geminiProfilesExpanded ? "收起其余槽位" : "快捷切号（其余 \(extra) 个）",
                    symbol: geminiProfilesExpanded ? "chevron.up" : "chevron.down",
                    tone: geminiProfilesExpanded ? .glass : .subtle,
                    height: 22,
                    target: self,
                    action: #selector(handleToggleGeminiProfiles)
                )
                foldBtn.symbolOnTrailing = true
                foldBtn.horizontalPadding = 8
                let foldRow = GlassUI.hStack([foldBtn, GlassUI.spacer()], spacing: 6)
                rows.addArrangedSubview(foldRow)
                foldRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
        }

        var actionViews: [NSView] = []
        if snap.geminiAppInstalled {
            let launchBtn = GlassPillButton(
                title: "启动 Gemini",
                symbol: "play.fill",
                tone: .accent,
                height: 23,
                target: self,
                action: #selector(handleLaunchGemini)
            )
            launchBtn.horizontalPadding = 9
            launchBtn.isEnabled = !snap.geminiIsBusy
            launchBtn.toolTip = "校验并自动恢复当前槽位快照后启动 Gemini.app"
            actionViews.append(launchBtn)
        }
        actionViews.append(GlassUI.spacer())
        if snap.geminiActiveProfile?.hasSnapshotBackup == true {
            let restoreBtn = GlassPillButton(
                title: "恢复",
                symbol: "key.fill",
                tone: snap.geminiNeedsRestore ? .accent : .subtle,
                height: 23,
                target: self,
                action: #selector(handleRestoreGeminiSnapshot)
            )
            restoreBtn.horizontalPadding = 8
            restoreBtn.isEnabled = !snap.geminiIsBusy
            restoreBtn.toolTip = "从本地 0600 快照恢复当前 Gemini 槽位登录凭证"
            actionViews.append(restoreBtn)
        }
        let addSlotBtn = GlassPillButton(
            title: "",
            symbol: "plus",
            tone: .subtle,
            height: 23,
            target: self,
            action: #selector(handleCreateGeminiSlot)
        )
        addSlotBtn.isCircular = true
        addSlotBtn.widthAnchor.constraint(equalToConstant: 23).isActive = true
        addSlotBtn.heightAnchor.constraint(equalToConstant: 23).isActive = true
        addSlotBtn.isEnabled = !snap.geminiIsBusy && snap.geminiAppInstalled
        addSlotBtn.toolTip = "新增独立槽位并启动 Gemini 登录新账号"
        actionViews.append(addSlotBtn)

        let actionRow = GlassUI.hStack(actionViews, spacing: 5)
        rows.addArrangedSubview(actionRow)
        actionRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true

        if let busy = snap.geminiBusyMessage, snap.geminiIsBusy {
            let lbl = GlassUI.label(busy, size: 10.5, color: .systemBlue)
            lbl.lineBreakMode = .byTruncatingTail
            rows.addArrangedSubview(lbl)
        } else if let err = snap.geminiErrorMessage, !err.isEmpty {
            let lbl = GlassUI.label(err, size: 10.5, color: .systemOrange)
            lbl.maximumNumberOfLines = 2
            lbl.lineBreakMode = .byWordWrapping
            rows.addArrangedSubview(lbl)
        }
    }

    private func orderedGeminiProfiles(_ profiles: [GeminiDesktopProfile],
                                       active: GeminiDesktopProfile?) -> [GeminiDesktopProfile] {
        guard let active else { return profiles }
        var result: [GeminiDesktopProfile] = []
        if let first = profiles.first(where: { $0.alias == active.alias }) {
            result.append(first)
        }
        for p in profiles where p.alias != active.alias {
            result.append(p)
        }
        return result
    }

    private func compactGeminiProfileRow(_ profile: GeminiDesktopProfile,
                                         isCurrent: Bool,
                                         disabledInteraction: Bool) -> NSView {
        let iconTint: NSColor = !profile.hasAnyValidAuth
            ? .systemOrange
            : (isCurrent ? .controlAccentColor : .secondaryLabelColor)
        let icon = GlassIconWell(symbol: "sparkle", diameter: 26, tint: iconTint)

        let titleLabel = GlassUI.label(profile.displayName, size: 12, weight: isCurrent ? .semibold : .regular)
        titleLabel.lineBreakMode = .byTruncatingTail

        let subLabel = GlassUI.label(profile.statusSummary, size: 10.5, color: .secondaryLabelColor)
        subLabel.lineBreakMode = .byTruncatingMiddle

        let tagLabel: NSTextField
        if !profile.hasAnyValidAuth {
            tagLabel = GlassUI.label("待登录", size: 10.5, weight: .medium, color: .systemOrange)
        } else if isCurrent {
            tagLabel = GlassUI.label("当前", size: 10.5, weight: .semibold, color: .systemGreen)
        } else {
            tagLabel = GlassUI.label("切换", size: 10.5, weight: .medium, color: .controlAccentColor)
        }
        tagLabel.setContentHuggingPriority(.required, for: .horizontal)
        tagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let textStack = GlassUI.vStack([titleLabel, subLabel], spacing: 1)
        let content = GlassUI.hStack([icon, textStack, GlassUI.spacer(), tagLabel], spacing: 8, alignment: .centerY)

        let row = ClickableActionRow(enabled: !disabledInteraction, onClick: { [weak self] in
            self?.actions.onSwitchGeminiProfile(profile.alias)
            self?.close()
        })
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

    private func makeAntigravityLaunchBar(snap: Snapshot,
                                          includeRestore: Bool,
                                          includeAdd: Bool) -> NSView {
        var views: [NSView] = []
        if snap.antigravityAppInstalled {
            let appBtn = GlassPillButton(
                title: "启动 App",
                symbol: "play.fill",
                tone: .accent,
                height: 23,
                target: self,
                action: #selector(handleLaunchAntigravityApp)
            )
            appBtn.horizontalPadding = 9
            appBtn.isEnabled = !snap.antigravityIsBusy
            appBtn.toolTip = "先同步当前账号登录凭证，再启动 Antigravity"
            views.append(appBtn)
        }
        if snap.antigravityIDEInstalled {
            let ideBtn = GlassPillButton(
                title: "IDE",
                tone: .glass,
                height: 23,
                target: self,
                action: #selector(handleLaunchAntigravityIDE)
            )
            ideBtn.horizontalPadding = 8
            ideBtn.isEnabled = !snap.antigravityIsBusy
            ideBtn.toolTip = "先同步当前账号登录凭证，再启动 Antigravity IDE"
            views.append(ideBtn)
        }
        views.append(GlassUI.spacer())
        if includeRestore {
            let restoreBtn = GlassPillButton(
                title: "恢复",
                symbol: "key.fill",
                tone: snap.antigravityHasLoggedOutTarget ? .accent : .subtle,
                height: 23,
                target: self,
                action: #selector(handleRestoreAntigravity)
            )
            restoreBtn.horizontalPadding = 8
            restoreBtn.isEnabled = !snap.antigravityIsBusy
            restoreBtn.toolTip = "立即重新注入当前记住的登录凭证"
            antigravityRestoreButton = restoreBtn
            views.append(restoreBtn)
        }
        if includeAdd {
            let addBtn = GlassPillButton(
                title: "",
                symbol: "plus",
                tone: .subtle,
                height: 23,
                target: self,
                action: #selector(handleLoginAntigravity)
            )
            addBtn.isCircular = true
            addBtn.widthAnchor.constraint(equalToConstant: 23).isActive = true
            addBtn.heightAnchor.constraint(equalToConstant: 23).isActive = true
            addBtn.isEnabled = !snap.antigravityIsBusy
            addBtn.toolTip = "添加新账号（浏览器登录）"
            views.append(addBtn)
        }
        return GlassUI.hStack(views, spacing: 5)
    }

    private func orderedAntigravityAccounts(_ accounts: [AntigravityAccount], active: AntigravityAccount?) -> [AntigravityAccount] {
        guard let active else { return accounts }
        var result: [AntigravityAccount] = []
        if let first = accounts.first(where: { $0.id == active.id }) {
            result.append(first)
        }
        for acc in accounts where acc.id != active.id {
            result.append(acc)
        }
        return result
    }

    private func compactAntigravityAccountRow(_ account: AntigravityAccount,
                                               isCurrent: Bool,
                                               syncedSummary: String?,
                                               disabledInteraction: Bool) -> NSView {
        let iconTint: NSColor = account.isUnavailable
            ? .systemRed
            : (isCurrent ? .controlAccentColor : .secondaryLabelColor)
        let iconSymbol = isCurrent ? "person.crop.circle.badge.checkmark" : "person.crop.circle"
        let icon = GlassIconWell(symbol: iconSymbol, diameter: 26, tint: iconTint)

        let titleLabel = GlassUI.label(account.displayName, size: 12, weight: isCurrent ? .semibold : .regular)
        titleLabel.lineBreakMode = .byTruncatingTail

        let subtitleText: String
        if let syncedSummary, !syncedSummary.isEmpty {
            subtitleText = "\(account.email) · \(syncedSummary)"
        } else {
            subtitleText = account.email
        }
        let subLabel = GlassUI.label(subtitleText, size: 10.5, color: .secondaryLabelColor)
        subLabel.lineBreakMode = .byTruncatingMiddle

        let tagLabel: NSTextField
        if account.banned {
            tagLabel = GlassUI.label("受限", size: 10.5, weight: .semibold, color: .systemRed)
        } else if account.disabled {
            tagLabel = GlassUI.label("停用", size: 10.5, weight: .medium, color: .secondaryLabelColor)
        } else if isCurrent {
            tagLabel = GlassUI.label("当前", size: 10.5, weight: .semibold, color: .systemGreen)
        } else {
            tagLabel = GlassUI.label("切换", size: 10.5, weight: .medium, color: .controlAccentColor)
        }
        tagLabel.setContentHuggingPriority(.required, for: .horizontal)
        tagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let textStack = GlassUI.vStack([titleLabel, subLabel], spacing: 1)
        let content = GlassUI.hStack([icon, textStack, GlassUI.spacer(), tagLabel], spacing: 8, alignment: .centerY)

        let row = ClickableActionRow(enabled: !disabledInteraction, onClick: { [weak self] in
            self?.actions.onSwitchAntigravityAccount(account)
        })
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
    @objc private func handleSelectAntigravityTab() { activeAccountTab = .antigravity; refresh() }
    @objc private func handleSelectGeminiTab() { activeAccountTab = .gemini; refresh() }
    @objc private func handleRefreshActiveAccountTab() {
        switch activeAccountTab {
        case .antigravity: actions.onRefreshAntigravity()
        case .gemini: actions.onRefreshGemini()
        }
        refresh()
    }
    @objc private func handleManageActiveAccountTab() {
        close()
        switch activeAccountTab {
        case .antigravity: actions.onManageAntigravity()
        case .gemini: actions.onManageGemini()
        }
    }
    @objc private func handleLaunchAntigravityApp() { actions.onLaunchAntigravity(.app); close() }
    @objc private func handleLaunchAntigravityIDE() { actions.onLaunchAntigravity(.ide); close() }
    @objc private func handleToggleAntigravityAccounts() { antigravityAccountsExpanded.toggle(); refresh() }
    @objc private func handleRestoreAntigravity() { actions.onRestoreAntigravityLogin(); refresh() }
    @objc private func handleRefreshAntigravity() { actions.onRefreshAntigravity(); refresh() }
    @objc private func handleLoginAntigravity() { actions.onLoginAntigravityAccount(); refresh() }
    @objc private func handleManageAntigravity() { close(); actions.onManageAntigravity() }
    @objc private func handleToggleGeminiProfiles() { geminiProfilesExpanded.toggle(); refresh() }
    @objc private func handleLaunchGemini() { actions.onLaunchGemini(); close() }
    @objc private func handleRestoreGeminiSnapshot() { actions.onRestoreGeminiSnapshot(); refresh() }
    @objc private func handleCreateGeminiSlot() { actions.onCreateGeminiSlot(); close() }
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

private final class ClickableActionRow: NSView {
    private let enabled: Bool
    private let onClick: () -> Void
    private var hovered = false
    private var tracking: NSTrackingArea?

    init(enabled: Bool, onClick: @escaping () -> Void) {
        self.enabled = enabled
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

    override func mouseEntered(with event: NSEvent) {
        guard enabled else { return }
        hovered = true
        updateBg()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateBg()
    }

    override func mouseUp(with event: NSEvent) {
        guard enabled else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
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
