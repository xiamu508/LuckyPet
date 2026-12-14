import Cocoa

/// Apple Liquid Glass 风格设置窗口：左侧半透明磨砂侧边栏 + 右侧轻盈玻璃卡片面板。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {

    enum Section: Int, CaseIterable {
        case reminder
        case quiet
        case delivery
        case pet
        case battery
        case antigravity
        case gemini
        case about

        var title: String {
            switch self {
            case .reminder: return "提醒节奏"
            case .quiet: return "免打扰时段"
            case .delivery: return "提醒方式"
            case .pet: return "桌宠外观"
            case .battery: return "设备与电量"
            case .antigravity: return "Antigravity"
            case .gemini: return "Gemini 桌面版"
            case .about: return "关于"
            }
        }

        var subtitle: String {
            switch self {
            case .reminder: return "到点由桌宠在桌面亲自喊你起来活动，默认每 45 分钟一次"
            case .quiet: return "在午休或夜间自动静默，不打断你的休息时间"
            case .delivery: return "自定义系统通知、提示音与桌宠气泡停留时长"
            case .pet: return "调整桌宠显示屏幕、缩放大小与日常互动行为"
            case .battery: return "在菜单栏实时追踪外设电量，并在低电量时自动提醒"
            case .antigravity: return "保留登录凭证防掉登、快捷无感切号（不查额度、不挂 AM 后台）"
            case .gemini: return "零钥匙串弹窗切换 macOS Gemini 槽位，本地快照防掉登（不查额度）"
            case .about: return "原生 macOS 桌宠助手，轻量常驻、配置完全本地保存"
            }
        }

        var symbol: String {
            switch self {
            case .reminder: return "bell.badge"
            case .quiet: return "moon.zzz"
            case .delivery: return "sparkles"
            case .pet: return "fish"
            case .battery: return "battery.75percent"
            case .antigravity: return "person.crop.circle.badge.checkmark"
            case .gemini: return "sparkle"
            case .about: return "info.circle"
            }
        }
    }

    private var window: NSWindow?
    private var prefs: Preferences?
    private var onChange: ((Preferences) -> Void)?
    private var onFireNow: (() -> Void)?
    private var onQuit: (() -> Void)?
    var onManageBattery: (() -> Void)?
    var onTogglePetVisibility: (() -> Void)?
    var onEnterBatterySection: (() -> Void)?
    var onEnterAntigravitySection: (() -> Void)?
    var onAntigravityRefresh: (() -> Void)?
    var onAntigravitySwitch: ((AntigravityAccount) -> Void)?
    var onAntigravityLaunch: ((AntigravitySwitchTarget) -> Void)?
    var onAntigravityRestore: (() -> Void)?
    var onAntigravityLogin: (() -> Void)?
    var onAntigravityBackup: (() -> Void)?
    var onAntigravityRestoreBackup: (() -> Void)?
    var onAntigravityStopAMBackground: (() -> Void)?
    var onEnterGeminiSection: (() -> Void)?
    var onGeminiRefresh: (() -> Void)?
    var onGeminiSwitch: ((String) -> Void)?
    var onGeminiLaunch: (() -> Void)?
    var onGeminiCreateSlot: (() -> Void)?
    var onGeminiBackupAll: (() -> Void)?
    var onGeminiRestoreActive: (() -> Void)?

    private weak var antigravityManager: AntigravityAccountManager?
    private weak var geminiManager: GeminiDesktopAccountManager?

    private var activeSection: Section = .reminder
    private var sidebarButtons: [Section: GlassSidebarItemButton] = [:]
    private var sectionViews: [Section: NSView] = [:]
    private var headerTitleLabel: NSTextField?
    private var headerSubtitleLabel: NSTextField?
    private var detailScrollView: NSScrollView?

    // 控件引用（支持原地同步，避免切换或重开时重建视图）
    private var reminderToggle: GlassSwitchControl?
    private var intervalBadge: GlassBadgeView?
    private var intervalStepper: NSStepper?
    private var quickIntervalButtons: [Int: GlassPillButton] = [:]
    private var messagesTextView: NSTextView?

    private var quietToggle: GlassSwitchControl?
    private var quietStartPicker: NSDatePicker?
    private var quietEndPicker: NSDatePicker?
    private var nightToggle: GlassSwitchControl?
    private var nightStartPicker: NSDatePicker?
    private var nightEndPicker: NSDatePicker?

    private var notificationToggle: GlassSwitchControl?
    private var soundToggle: GlassSwitchControl?
    private var breakBadge: GlassBadgeView?
    private var breakStepper: NSStepper?

    private var petHidden = false
    private var petVisibilityButton: GlassPillButton?
    private var petVisibilitySubtitleLabel: NSTextField?
    private var displayPopup: NSPopUpButton?
    private var scaleSlider: NSSlider?
    private var scaleBadge: GlassBadgeView?
    private var quickScaleButtons: [Int: GlassPillButton] = [:]
    private var alwaysOnTopToggle: GlassSwitchControl?
    private var randomActionsToggle: GlassSwitchControl?
    private var launchAtLoginToggle: GlassSwitchControl?

    private var mouseBatteryToggle: GlassSwitchControl?
    private var lowBatteryAlertToggle: GlassSwitchControl?
    private var batterySelectionLabel: NSTextField?

    private var agKeepLoginToggle: GlassSwitchControl?
    private var agAutoBackupToggle: GlassSwitchControl?
    private var agBubbleToggle: GlassSwitchControl?
    private var agDisableAMBgToggle: GlassSwitchControl?
    private var agTargetButtons: [AntigravitySwitchTarget: GlassPillButton] = [:]
    private var agAccountsStack: NSStackView?
    private var agStatusLabel: NSTextField?
    private var agBackupStatusLabel: NSTextField?
    private var agAMBgBadge: GlassBadgeView?
    private var agCLIPathLabel: NSTextField?
    private var agAccountIndex: [String: AntigravityAccount] = [:]
    private var agActionButtons: [GlassPillButton] = []

    private var geminiKeepLoginToggle: GlassSwitchControl?
    private var geminiAutoBackupToggle: GlassSwitchControl?
    private var geminiBubbleToggle: GlassSwitchControl?
    private var geminiProfilesStack: NSStackView?
    private var geminiStatusLabel: NSTextField?
    private var geminiBackupStatusLabel: NSTextField?
    private var geminiActionButtons: [GlassPillButton] = []

    func bindGeminiManager(_ manager: GeminiDesktopAccountManager) {
        geminiManager = manager
        updateGeminiSection()
    }

    func updateGeminiSection() {
        guard let manager = geminiManager else { return }
        for btn in geminiActionButtons {
            btn.isEnabled = !manager.isBusy
        }

        if let backupLbl = geminiBackupStatusLabel {
            let count = manager.backedUpCount
            if count > 0 {
                if let date = manager.lastBackupDate {
                    let fmt = DateFormatter()
                    fmt.dateFormat = "MM-dd HH:mm"
                    backupLbl.stringValue = "已保留 \(count) 个槽位快照（0600 权限 · 更新于 \(fmt.string(from: date))）"
                } else {
                    backupLbl.stringValue = "已保留 \(count) 个槽位快照（0600 权限）"
                }
            } else {
                backupLbl.stringValue = "尚未生成本地快照（检测到有效 auth 凭证后自动保存）"
            }
        }

        if let statusLbl = geminiStatusLabel {
            if manager.isBusy, let busy = manager.busyMessage {
                statusLbl.stringValue = busy
                statusLbl.textColor = .systemBlue
                statusLbl.isHidden = false
            } else if let err = manager.lastErrorMessage, !err.isEmpty {
                statusLbl.stringValue = err
                statusLbl.textColor = .systemOrange
                statusLbl.isHidden = false
            } else if let ok = manager.lastStatusMessage, !ok.isEmpty {
                statusLbl.stringValue = ok
                statusLbl.textColor = .systemGreen
                statusLbl.isHidden = false
            } else {
                statusLbl.stringValue = ""
                statusLbl.isHidden = true
            }
        }

        if let stack = geminiProfilesStack {
            for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
            if manager.profiles.isEmpty {
                let text = manager.isGeminiAppInstalled
                    ? "暂未发现 Gemini 登录槽位，点击「启动 Gemini」完成首次登录后刷新即可自动接管。"
                    : "未检测到 /Applications/Gemini.app，请先安装 macOS 版 Gemini 桌面应用。"
                let lbl = GlassUI.label(text, size: 12, color: .secondaryLabelColor)
                lbl.maximumNumberOfLines = 2
                lbl.lineBreakMode = .byWordWrapping
                stack.addArrangedSubview(lbl)
            } else {
                let activeAlias = manager.activeProfile?.alias
                for (index, profile) in manager.profiles.enumerated() {
                    if index > 0 {
                        let divider = GlassDividerView()
                        stack.addArrangedSubview(divider)
                        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                    }
                    let row = makeGeminiProfileRow(profile, isCurrent: profile.alias == activeAlias, busy: manager.isBusy)
                    stack.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                }
            }
        }
    }

    private func makeGeminiProfileRow(_ profile: GeminiDesktopProfile,
                                      isCurrent: Bool,
                                      busy: Bool) -> NSView {
        let tint: NSColor = !profile.hasAnyValidAuth ? .systemOrange : (isCurrent ? .controlAccentColor : .secondaryLabelColor)
        let icon = GlassIconWell(symbol: "sparkle", diameter: 32, tint: tint)

        var titleViews: [NSView] = [
            GlassUI.label(profile.displayName, size: 13, weight: isCurrent ? .semibold : .medium)
        ]
        if isCurrent {
            let b = GlassBadgeView()
            b.configure(text: "当前", color: .systemGreen, showsDot: true)
            titleViews.append(b)
        } else if !profile.hasAnyValidAuth {
            let b = GlassBadgeView()
            b.configure(text: "待登录", color: .systemOrange, showsDot: false)
            titleViews.append(b)
        }

        let sub = GlassUI.label(profile.statusSummary, size: 11, color: .secondaryLabelColor)
        sub.lineBreakMode = .byTruncatingMiddle
        let infoStack = GlassUI.vStack([GlassUI.hStack(titleViews, spacing: 6), sub], spacing: 2)

        let renameBtn = GlassPillButton(
            title: "改名",
            tone: .subtle,
            height: 25,
            target: self,
            action: #selector(geminiRenameTapped(_:))
        )
        renameBtn.identifier = NSUserInterfaceItemIdentifier(profile.alias)
        renameBtn.horizontalPadding = 8

        let switchBtn = GlassPillButton(
            title: isCurrent ? "重新启动" : "切换并启动",
            symbol: isCurrent ? "play.fill" : "arrow.left.arrow.right",
            tone: isCurrent ? .glass : .accent,
            height: 25,
            target: self,
            action: #selector(geminiSwitchTapped(_:))
        )
        switchBtn.identifier = NSUserInterfaceItemIdentifier(profile.alias)
        switchBtn.isEnabled = !busy

        return GlassUI.hStack([icon, infoStack, GlassUI.spacer(), renameBtn, switchBtn], spacing: 8, alignment: .centerY)
    }

    func bindAntigravityManager(_ manager: AntigravityAccountManager) {
        antigravityManager = manager
        updateAntigravitySection()
    }

    func updateAntigravitySection() {
        guard let manager = antigravityManager else { return }
        agAccountIndex = Dictionary(uniqueKeysWithValues: manager.accounts.map { ($0.id, $0) })

        for btn in agActionButtons {
            btn.isEnabled = manager.isCLIAvailable && !manager.isBusy
        }

        if let badge = agAMBgBadge {
            if manager.isAMGUIRunning {
                badge.configure(text: "AM 界面运行中", color: .systemOrange, showsDot: true)
            } else {
                badge.configure(text: "AM 零后台运行", color: .systemGreen, showsDot: true)
            }
        }

        if let pathLabel = agCLIPathLabel {
            if let path = manager.cliPath {
                pathLabel.stringValue = path
                pathLabel.textColor = .secondaryLabelColor
            } else {
                pathLabel.stringValue = "未检测到 am 可执行文件，请先安装 Antigravity Manager 或手动选择"
                pathLabel.textColor = .systemOrange
            }
        }

        if let backupLabel = agBackupStatusLabel {
            if manager.backupFileExists {
                if let date = manager.lastBackupDate {
                    let fmt = DateFormatter()
                    fmt.dateFormat = "MM-dd HH:mm"
                    backupLabel.stringValue = "已在 LuckyPet 本地保留凭证（0600 权限 · 更新于 \(fmt.string(from: date))）"
                } else {
                    backupLabel.stringValue = "已在 LuckyPet 本地保留凭证备份（0600 权限）"
                }
            } else {
                backupLabel.stringValue = "尚未创建本地凭证备份（首次刷新账号后自动保存）"
            }
        }

        if let statusLabel = agStatusLabel {
            if manager.isBusy, let busy = manager.busyMessage {
                statusLabel.stringValue = busy
                statusLabel.textColor = .systemBlue
                statusLabel.isHidden = false
            } else if let err = manager.lastErrorMessage, !err.isEmpty {
                statusLabel.stringValue = err
                statusLabel.textColor = .systemOrange
                statusLabel.isHidden = false
            } else if let ok = manager.lastStatusMessage, !ok.isEmpty {
                statusLabel.stringValue = ok
                statusLabel.textColor = .systemGreen
                statusLabel.isHidden = false
            } else {
                statusLabel.stringValue = ""
                statusLabel.isHidden = true
            }
        }

        if let stack = agAccountsStack {
            for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
            if !manager.isCLIAvailable {
                let lbl = GlassUI.label("请先安装 Antigravity Manager 或在下方选择 am CLI 路径。",
                                        size: 12, color: .secondaryLabelColor)
                stack.addArrangedSubview(lbl)
            } else if manager.accounts.isEmpty {
                let lbl = GlassUI.label("暂无已登录账号，点击「添加账号」在浏览器完成 Google 登录即可保存凭证。",
                                        size: 12, color: .secondaryLabelColor)
                lbl.maximumNumberOfLines = 2
                lbl.lineBreakMode = .byWordWrapping
                stack.addArrangedSubview(lbl)
            } else {
                let activeID = manager.activeAccount?.id
                for (index, account) in manager.accounts.enumerated() {
                    if index > 0 {
                        let divider = GlassDividerView()
                        stack.addArrangedSubview(divider)
                        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                    }
                    let isCurrent = account.id == activeID
                    let hostSummary = manager.syncedHostsSummary(for: account.email)
                    let row = makeAntigravityAccountRow(account, isCurrent: isCurrent,
                                                        hostSummary: hostSummary,
                                                        busy: manager.isBusy)
                    stack.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                }
            }
        }
    }

    private func makeAntigravityAccountRow(_ account: AntigravityAccount,
                                           isCurrent: Bool,
                                           hostSummary: String,
                                           busy: Bool) -> NSView {
        let tint: NSColor = account.isUnavailable ? .systemRed : (isCurrent ? .controlAccentColor : .secondaryLabelColor)
        let icon = GlassIconWell(
            symbol: isCurrent ? "person.crop.circle.badge.checkmark" : "person.crop.circle",
            diameter: 32,
            tint: tint
        )

        let nameRowViews: [NSView] = [
            GlassUI.label(account.displayName, size: 13, weight: isCurrent ? .semibold : .medium)
        ] + (isCurrent ? [{
            let b = GlassBadgeView()
            b.configure(text: "当前", color: .systemGreen, showsDot: true)
            return b
        }()] : []) + (account.isUnavailable ? [{
            let b = GlassBadgeView()
            b.configure(text: account.banned ? "受限" : "停用", color: .systemRed, showsDot: false)
            return b
        }()] : [])

        let sub = GlassUI.label("\(account.email) · \(hostSummary)", size: 11, color: .secondaryLabelColor)
        sub.lineBreakMode = .byTruncatingMiddle

        let infoStack = GlassUI.vStack([GlassUI.hStack(nameRowViews, spacing: 6), sub], spacing: 2)

        let btnTitle = isCurrent ? "重新注入" : "切换"
        let btn = GlassPillButton(
            title: btnTitle,
            symbol: isCurrent ? "arrow.triangle.2.circlepath" : "arrow.left.arrow.right",
            tone: isCurrent ? .glass : .accent,
            height: 26,
            target: self,
            action: #selector(antigravitySwitchTapped(_:))
        )
        btn.identifier = NSUserInterfaceItemIdentifier(account.id)
        btn.isEnabled = !busy && !account.isUnavailable

        return GlassUI.hStack([icon, infoStack, GlassUI.spacer(), btn], spacing: 10, alignment: .centerY)
    }

    func updatePetVisibility(hidden: Bool) {
        petHidden = hidden
        petVisibilityButton?.title = hidden ? "显示桌宠" : "隐藏桌宠"
        petVisibilityButton?.symbolName = hidden ? "eye" : "eye.slash"
        petVisibilityButton?.tone = hidden ? .accent : .glass
        petVisibilityButton?.toolTip = hidden ? "点击显示桌宠" : "点击隐藏桌宠"
        petVisibilitySubtitleLabel?.stringValue = hidden
            ? "当前已隐藏，点击右侧按钮恢复显示（久坐提醒通知仍正常工作）"
            : "当前正在桌面显示，需要专注时可一键隐藏"
    }

    func updateBatterySelection(_ updated: Preferences) {
        prefs?.batteryDeviceID = updated.batteryDeviceID
        prefs?.batteryDeviceName = updated.batteryDeviceName
        updateMouseBatteryVisibility(updated.showMouseBattery)
        updateLowBatteryAlert(updated.lowBatteryAlertEnabled)
        batterySelectionLabel?.stringValue = updated.batteryDeviceName ?? "MCHOSE A5 Pro Max"
    }

    func updateMouseBatteryVisibility(_ visible: Bool) {
        prefs?.showMouseBattery = visible
        mouseBatteryToggle?.state = visible ? .on : .off
        mouseBatteryToggle?.needsDisplay = true
    }

    func updateLowBatteryAlert(_ enabled: Bool) {
        prefs?.lowBatteryAlertEnabled = enabled
        lowBatteryAlertToggle?.state = enabled ? .on : .off
        lowBatteryAlertToggle?.needsDisplay = true
    }

    func show(prefs: Preferences,
              initialSection: Section? = nil,
              onChange: @escaping (Preferences) -> Void,
              onFireNow: @escaping () -> Void,
              onQuit: @escaping () -> Void) {
        self.prefs = prefs
        self.onChange = onChange
        self.onFireNow = onFireNow
        self.onQuit = onQuit

        if window == nil {
            buildWindow()
        }
        syncControls(from: prefs)
        if let initialSection {
            selectSection(initialSection)
        }
        window?.collectionBehavior.insert(.moveToActiveSpace)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - 窗口搭建

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "LuckyPet · 设置"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 640, height: 460)
        w.maxSize = NSSize(width: 1080, height: 860)
        w.setFrameAutosaveName("LuckyPet.SettingsWindow.Glass")
        w.delegate = self
        GlassUI.applyGlassWindowStyle(w)
        if !w.setFrameUsingName("LuckyPet.SettingsWindow.Glass") {
            w.center()
        }
        window = w

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 520))
        root.autoresizingMask = [.width, .height]

        let sidebar = buildSidebar()
        let verticalDivider = GlassDividerView(axis: .vertical)
        let mainPane = buildMainPane()

        root.addSubview(sidebar)
        root.addSubview(mainPane)
        sidebar.addSubview(verticalDivider)

        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 204),

            verticalDivider.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            verticalDivider.topAnchor.constraint(equalTo: sidebar.topAnchor),
            verticalDivider.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),

            mainPane.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            mainPane.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            mainPane.topAnchor.constraint(equalTo: root.topAnchor),
            mainPane.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        w.contentView = root
        selectSection(activeSection)
    }

    private func buildSidebar() -> NSView {
        let bg = GlassWindowBackgroundView(material: .sidebar)
        bg.translatesAutoresizingMaskIntoConstraints = false

        let brand = GlassUI.hStack([
            LuckyPetBrandBadge(size: 32),
            GlassUI.vStack([
                GlassUI.label("LuckyPet", size: 14, weight: .semibold),
                GlassUI.label("v\(appVersion())", size: 10.5, color: .secondaryLabelColor)
            ], spacing: 1)
        ], spacing: 10)
        brand.translatesAutoresizingMaskIntoConstraints = false

        let navStack = NSStackView()
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 4
        navStack.translatesAutoresizingMaskIntoConstraints = false

        let groups: [(String, [Section])] = [
            ("久坐提醒", [.reminder, .quiet, .delivery]),
            ("桌宠与工具", [.pet, .battery, .antigravity, .gemini]),
            ("其他", [.about])
        ]
        sidebarButtons.removeAll()
        for (idx, (groupTitle, items)) in groups.enumerated() {
            if idx > 0 {
                let gap = NSView()
                gap.translatesAutoresizingMaskIntoConstraints = false
                gap.heightAnchor.constraint(equalToConstant: 8).isActive = true
                navStack.addArrangedSubview(gap)
            }
            let header = GlassUI.label(groupTitle, size: 11, weight: .semibold, color: .secondaryLabelColor)
            let wrap = NSView()
            wrap.translatesAutoresizingMaskIntoConstraints = false
            header.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(header)
            NSLayoutConstraint.activate([
                header.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 10),
                header.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
                header.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 2),
                header.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2)
            ])
            navStack.addArrangedSubview(wrap)
            wrap.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true

            for section in items {
                let customIcon: NSImage? = (section == .pet)
                    ? LuckyPetBrandMark.templateImage(size: NSSize(width: 17, height: 17), color: .black, template: true)
                    : nil
                let btn = GlassSidebarItemButton(title: section.title, symbol: section.symbol,
                                                 customIcon: customIcon,
                                                 target: self, action: #selector(sidebarTapped(_:)))
                btn.tag = section.rawValue
                sidebarButtons[section] = btn
                navStack.addArrangedSubview(btn)
                btn.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
            }
        }

        // 底部圆形液态玻璃快捷按钮（参考 macOS 26 侧边栏底栏）
        let quitBtn = makeCircleUtilityButton(symbol: "power", tooltip: "退出桌宠", tone: .glass, action: #selector(doQuit))
        let testBtn = makeCircleUtilityButton(symbol: "play.fill", tooltip: "立即试一次提醒", tone: .glass, action: #selector(doFireNow))
        let dirBtn = makeCircleUtilityButton(symbol: "folder", tooltip: "打开配置目录", tone: .glass, action: #selector(doOpenConfigDir))
        let footerBar = GlassUI.hStack([quitBtn, GlassUI.spacer(), testBtn, dirBtn], spacing: 8)
        footerBar.translatesAutoresizingMaskIntoConstraints = false

        bg.addSubview(brand)
        bg.addSubview(navStack)
        bg.addSubview(footerBar)

        NSLayoutConstraint.activate([
            brand.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 16),
            brand.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -16),
            brand.topAnchor.constraint(equalTo: bg.topAnchor, constant: 44),

            navStack.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 12),
            navStack.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -12),
            navStack.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 18),

            footerBar.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 14),
            footerBar.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -14),
            footerBar.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -14)
        ])
        return bg
    }

    private func makeCircleUtilityButton(symbol: String, tooltip: String,
                                         tone: GlassPillButton.Tone, action: Selector) -> GlassPillButton {
        let b = GlassPillButton(title: "", symbol: symbol, tone: tone, height: 30, target: self, action: action)
        b.isCircular = true
        b.toolTip = tooltip
        b.setAccessibilityLabel(tooltip)
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        b.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return b
    }

    private func buildMainPane() -> NSView {
        let pane = GlassWindowBackgroundView(material: .underWindowBackground)
        pane.translatesAutoresizingMaskIntoConstraints = false

        // 顶部透明标题栏区（参考 Vorssaint 设置顶栏：简洁大标题 + 浮动胶囊操作）
        let titleLbl = GlassUI.label("", size: 19, weight: .semibold)
        let subLbl = GlassUI.label("", size: 11.5, color: .secondaryLabelColor)
        subLbl.lineBreakMode = .byTruncatingTail
        headerTitleLabel = titleLbl
        headerSubtitleLabel = subLbl

        let liveBadge = GlassBadgeView()
        liveBadge.configure(text: "修改立即生效", color: .systemBlue, showsDot: true)

        let doneBtn = GlassPillButton(title: "完成", tone: .glass, height: 28, target: self, action: #selector(doClose))
        doneBtn.keyEquivalent = "\r"

        let headerLeft = GlassUI.vStack([titleLbl, subLbl], spacing: 2)
        let headerRow = GlassUI.hStack([headerLeft, GlassUI.spacer(), liveBadge, doneBtn], spacing: 10, alignment: .centerY)
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let headerDivider = GlassDividerView()

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        detailScrollView = scroll

        let doc = GlassFlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc

        let sectionHost = NSView()
        sectionHost.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(sectionHost)

        let initialPrefs = prefs ?? Preferences()
        sectionViews = [
            .reminder: buildReminderSection(initialPrefs),
            .quiet: buildQuietSection(initialPrefs),
            .delivery: buildDeliverySection(initialPrefs),
            .pet: buildPetSection(initialPrefs),
            .battery: buildBatterySection(initialPrefs),
            .antigravity: buildAntigravitySection(initialPrefs),
            .gemini: buildGeminiSection(initialPrefs),
            .about: buildAboutSection()
        ]

        var activeConstraints: [NSLayoutConstraint] = [
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            sectionHost.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 22),
            sectionHost.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -22),
            sectionHost.topAnchor.constraint(equalTo: doc.topAnchor, constant: 16),
            sectionHost.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -22)
        ]

        for (_, view) in sectionViews {
            view.translatesAutoresizingMaskIntoConstraints = false
            sectionHost.addSubview(view)
            activeConstraints.append(contentsOf: [
                view.leadingAnchor.constraint(equalTo: sectionHost.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: sectionHost.trailingAnchor),
                view.topAnchor.constraint(equalTo: sectionHost.topAnchor),
                view.bottomAnchor.constraint(lessThanOrEqualTo: sectionHost.bottomAnchor)
            ])
        }

        pane.addSubview(headerRow)
        pane.addSubview(headerDivider)
        pane.addSubview(scroll)

        NSLayoutConstraint.activate(activeConstraints + [
            headerRow.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 22),
            headerRow.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -22),
            headerRow.topAnchor.constraint(equalTo: pane.topAnchor, constant: 22),

            headerDivider.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 22),
            headerDivider.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -22),
            headerDivider.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),

            scroll.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: pane.bottomAnchor)
        ])

        return pane
    }

    private func selectSection(_ section: Section) {
        activeSection = section
        headerTitleLabel?.stringValue = section.title
        headerSubtitleLabel?.stringValue = section.subtitle
        for (sec, btn) in sidebarButtons {
            btn.isSelectedItem = (sec == section)
        }
        for (sec, view) in sectionViews {
            view.isHidden = (sec != section)
        }
        detailScrollView?.contentView.scroll(to: .zero)
        if let clip = detailScrollView?.contentView {
            detailScrollView?.reflectScrolledClipView(clip)
        }
        if section == .battery {
            onEnterBatterySection?()
        } else if section == .antigravity {
            onEnterAntigravitySection?()
        } else if section == .gemini {
            onEnterGeminiSection?()
        }
    }

    // MARK: - 卡片封装

    private func glassSectionCard(title: String? = nil, rows: [NSView], addDividers: Bool = true) -> NSView {
        let card = GlassCardView(style: .elevated, cornerRadius: 16)
        card.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let title {
            let header = GlassUI.label(title, size: 11.5, weight: .semibold, color: .secondaryLabelColor)
            stack.addArrangedSubview(header)
        }

        for (index, row) in rows.enumerated() {
            if addDividers, index > 0 {
                let divider = GlassDividerView()
                stack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14)
        ])
        return card
    }

    private func sectionStack(_ cards: [NSView]) -> NSView {
        let s = NSStackView()
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 14
        for card in cards {
            s.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true
        }
        return s
    }

    // MARK: - 各分组页面

    private func buildReminderSection(_ prefs: Preferences) -> NSView {
        let enabled = GlassSwitchControl(
            title: "启用定时提醒",
            subtitle: "按设定间隔由桌宠主动提醒起身活动",
            on: prefs.reminderEnabled,
            target: self,
            action: #selector(toggleReminder(_:))
        )
        reminderToggle = enabled

        let badge = GlassBadgeView()
        badge.configure(text: "\(prefs.intervalMinutes) 分钟", color: .controlAccentColor, showsDot: false)
        intervalBadge = badge

        let stepper = NSStepper()
        stepper.minValue = 1
        stepper.maxValue = 240
        stepper.increment = 5
        stepper.integerValue = prefs.intervalMinutes
        stepper.target = self
        stepper.action = #selector(stepperChanged(_:))
        stepper.controlSize = .small
        intervalStepper = stepper

        let intervalRow = GlassUI.hStack([
            GlassUI.vStack([
                GlassUI.label("提醒间隔", size: 13),
                GlassUI.label("支持 1–240 分钟自由微调", size: 11, color: .secondaryLabelColor)
            ], spacing: 2),
            GlassUI.spacer(),
            badge,
            stepper
        ], spacing: 10)

        quickIntervalButtons.removeAll()
        var quickViews: [NSView] = []
        for m in [25, 45, 60, 90] {
            let b = GlassPillButton(
                title: "\(m) 分钟",
                tone: prefs.intervalMinutes == m ? .accent : .glass,
                height: 26,
                target: self,
                action: #selector(quickInterval(_:))
            )
            b.tag = m
            quickIntervalButtons[m] = b
            quickViews.append(b)
        }
        quickViews.append(GlassUI.spacer())
        let fireBtn = GlassPillButton(title: "立即试一次", symbol: "play.fill", tone: .glass,
                                      height: 26, target: self, action: #selector(doFireNow))
        quickViews.append(fireBtn)
        let quickRow = GlassUI.hStack(quickViews, spacing: 6)

        let rhythmCard = glassSectionCard(title: "节律控制", rows: [enabled, intervalRow, quickRow])

        // 文案编辑卡片
        let restoreBtn = GlassPillButton(title: "恢复默认", symbol: "arrow.counterclockwise", tone: .subtle,
                                         height: 24, target: self, action: #selector(restoreMessages))
        let msgHeader = GlassUI.hStack([
            GlassUI.vStack([
                GlassUI.label("提醒文案", size: 13, weight: .medium),
                GlassUI.label("每行一条，到点随机挑选一句显示在桌宠气泡中", size: 11, color: .secondaryLabelColor)
            ], spacing: 2),
            GlassUI.spacer(),
            restoreBtn
        ])

        let inset = GlassCardView(style: .inset, cornerRadius: 12)
        inset.translatesAutoresizingMaskIntoConstraints = false
        let textScroll = NSScrollView()
        textScroll.translatesAutoresizingMaskIntoConstraints = false
        textScroll.hasVerticalScroller = true
        textScroll.autohidesScrollers = true
        textScroll.drawsBackground = false
        textScroll.borderType = .noBorder

        let tv = NSTextView()
        tv.isRichText = false
        tv.drawsBackground = false
        tv.font = .systemFont(ofSize: 12.5)
        tv.textColor = .labelColor
        tv.insertionPointColor = .controlAccentColor
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.string = prefs.reminderMessages.joined(separator: "\n")
        tv.delegate = self
        tv.autoresizingMask = [.width]
        textScroll.documentView = tv
        messagesTextView = tv

        inset.addSubview(textScroll)
        NSLayoutConstraint.activate([
            inset.heightAnchor.constraint(equalToConstant: 140),
            textScroll.leadingAnchor.constraint(equalTo: inset.leadingAnchor, constant: 4),
            textScroll.trailingAnchor.constraint(equalTo: inset.trailingAnchor, constant: -4),
            textScroll.topAnchor.constraint(equalTo: inset.topAnchor, constant: 4),
            textScroll.bottomAnchor.constraint(equalTo: inset.bottomAnchor, constant: -4)
        ])

        let msgCard = glassSectionCard(rows: [msgHeader, inset], addDividers: false)
        return sectionStack([rhythmCard, msgCard])
    }

    private func makeTimePicker(_ hhmm: String) -> NSDatePicker {
        let p = NSDatePicker()
        p.datePickerStyle = .textFieldAndStepper
        p.datePickerElements = .hourMinute
        p.dateValue = Self.timeToDate(hhmm)
        p.target = self
        p.action = #selector(timeChanged(_:))
        p.controlSize = .small
        return p
    }

    private func buildQuietSection(_ prefs: Preferences) -> NSView {
        let qToggle = GlassSwitchControl(
            title: "午休时段不提醒",
            subtitle: "午间小憩时自动暂停久坐提醒",
            on: prefs.quietHoursEnabled,
            target: self,
            action: #selector(toggleQuiet(_:))
        )
        quietToggle = qToggle
        let qStart = makeTimePicker(prefs.quietStart)
        let qEnd = makeTimePicker(prefs.quietEnd)
        quietStartPicker = qStart
        quietEndPicker = qEnd
        let qRange = GlassUI.hStack([
            GlassUI.label("午休时间段", size: 13),
            GlassUI.spacer(),
            GlassUI.label("从", size: 12, color: .secondaryLabelColor),
            qStart,
            GlassUI.label("至", size: 12, color: .secondaryLabelColor),
            qEnd
        ], spacing: 8)
        let lunchCard = glassSectionCard(title: "午休静默", rows: [qToggle, qRange])

        let nToggle = GlassSwitchControl(
            title: "夜间不提醒",
            subtitle: "支持跨午夜区间，例如 23:00 至次日 08:00",
            on: prefs.nightSilenceEnabled,
            target: self,
            action: #selector(toggleNight(_:))
        )
        nightToggle = nToggle
        let nStart = makeTimePicker(prefs.nightStart)
        let nEnd = makeTimePicker(prefs.nightEnd)
        nightStartPicker = nStart
        nightEndPicker = nEnd
        let nRange = GlassUI.hStack([
            GlassUI.label("夜间时间段", size: 13),
            GlassUI.spacer(),
            GlassUI.label("从", size: 12, color: .secondaryLabelColor),
            nStart,
            GlassUI.label("至", size: 12, color: .secondaryLabelColor),
            nEnd
        ], spacing: 8)
        let nightCard = glassSectionCard(title: "夜间静默", rows: [nToggle, nRange])

        return sectionStack([lunchCard, nightCard])
    }

    private func buildDeliverySection(_ prefs: Preferences) -> NSView {
        let notif = GlassSwitchControl(
            title: "发送系统通知（通知中心）",
            subtitle: "在屏幕右上角同步展示系统横幅提醒",
            on: prefs.showSystemNotification,
            target: self,
            action: #selector(toggleNotification(_:))
        )
        notificationToggle = notif

        let sound = GlassSwitchControl(
            title: "提醒时播放提示音",
            subtitle: "使用系统清脆玻璃提示音轻声提醒",
            on: prefs.playSound,
            target: self,
            action: #selector(toggleSound(_:))
        )
        soundToggle = sound

        let channelCard = glassSectionCard(title: "提示通道", rows: [notif, sound])

        let badge = GlassBadgeView()
        badge.configure(text: "\(prefs.breakSeconds) 秒", color: .controlAccentColor, showsDot: false)
        breakBadge = badge

        let stepper = NSStepper()
        stepper.minValue = 4
        stepper.maxValue = 60
        stepper.increment = 2
        stepper.integerValue = prefs.breakSeconds
        stepper.target = self
        stepper.action = #selector(breakChanged(_:))
        stepper.controlSize = .small
        breakStepper = stepper

        let bubbleRow = GlassUI.hStack([
            GlassUI.vStack([
                GlassUI.label("气泡停留时长", size: 13),
                GlassUI.label("桌宠头顶气泡在自动收起前的显示秒数（4–60 秒）", size: 11, color: .secondaryLabelColor)
            ], spacing: 2),
            GlassUI.spacer(),
            badge,
            stepper
        ], spacing: 10)
        let bubbleCard = glassSectionCard(title: "桌面气泡", rows: [bubbleRow])

        return sectionStack([channelCard, bubbleCard])
    }

    private func buildPetSection(_ prefs: Preferences) -> NSView {
        let visSubtitle = GlassUI.label(
            petHidden ? "当前已隐藏，点击右侧按钮恢复显示（久坐提醒通知仍正常工作）" : "当前正在桌面显示，需要专注时可一键隐藏",
            size: 11,
            color: .secondaryLabelColor
        )
        petVisibilitySubtitleLabel = visSubtitle

        let visBtn = GlassPillButton(
            title: petHidden ? "显示桌宠" : "隐藏桌宠",
            symbol: petHidden ? "eye" : "eye.slash",
            tone: petHidden ? .accent : .glass,
            height: 26,
            target: self,
            action: #selector(togglePetVisibilityTapped)
        )
        visBtn.toolTip = petHidden ? "点击显示桌宠" : "点击隐藏桌宠"
        petVisibilityButton = visBtn

        let visibilityRow = GlassUI.hStack([
            GlassUI.vStack([
                GlassUI.label("桌面宠物显示", size: 13),
                visSubtitle
            ], spacing: 2),
            GlassUI.spacer(),
            visBtn
        ], spacing: 10)

        let popup = NSPopUpButton()
        popup.controlSize = .small
        popup.target = self
        popup.action = #selector(displayChanged(_:))
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true
        displayPopup = popup
        reloadDisplays(selectedDisplayID: prefs.preferredDisplayID)

        let displayRow = GlassUI.hStack([
            GlassUI.vStack([
                GlassUI.label("分配到显示器", size: 13),
                GlassUI.label("固定在指定屏幕或跟随桌宠当前位置", size: 11, color: .secondaryLabelColor)
            ], spacing: 2),
            GlassUI.spacer(),
            popup
        ])

        let slider = NSSlider(value: prefs.petScale, minValue: 0.35, maxValue: 1.15,
                              target: self, action: #selector(scaleChanged(_:)))
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 190).isActive = true
        scaleSlider = slider

        let sBadge = GlassBadgeView()
        sBadge.configure(text: "\(Int(round(prefs.petScale * 100)))%", color: .controlAccentColor, showsDot: false)
        scaleBadge = sBadge

        let sliderRow = GlassUI.hStack([
            GlassUI.label("缩放大小", size: 13),
            GlassUI.spacer(),
            slider,
            sBadge
        ], spacing: 10)

        quickScaleButtons.removeAll()
        var scalePills: [NSView] = [GlassUI.label("快捷比例", size: 12, color: .secondaryLabelColor), GlassUI.spacer()]
        for (name, pct) in [("小 45%", 45), ("中 55%", 55), ("大 75%", 75), ("特大 95%", 95)] {
            let b = GlassPillButton(
                title: name,
                tone: abs(Int(round(prefs.petScale * 100)) - pct) <= 2 ? .accent : .glass,
                height: 24,
                target: self,
                action: #selector(quickScale(_:))
            )
            b.tag = pct
            quickScaleButtons[pct] = b
            scalePills.append(b)
        }
        let scalePresetsRow = GlassUI.hStack(scalePills, spacing: 6)

        let appearanceCard = glassSectionCard(title: "显示与尺寸", rows: [visibilityRow, displayRow, sliderRow, scalePresetsRow])

        let top = GlassSwitchControl(
            title: "始终置顶",
            subtitle: "保持桌宠悬浮在其他应用窗口之上",
            on: prefs.alwaysOnTop,
            target: self,
            action: #selector(toggleTop(_:))
        )
        alwaysOnTopToggle = top

        let random = GlassSwitchControl(
            title: "空闲时随机表演小动作",
            subtitle: "待机时偶尔自主播放可爱的趣味动画",
            on: prefs.randomActionsEnabled,
            target: self,
            action: #selector(toggleRandom(_:))
        )
        randomActionsToggle = random

        let launch = GlassSwitchControl(
            title: "开机自动启动",
            subtitle: "登录 macOS 时自动启动 LuckyPet",
            on: prefs.launchAtLogin,
            target: self,
            action: #selector(toggleLaunch(_:))
        )
        launchAtLoginToggle = launch

        let behaviorCard = glassSectionCard(title: "行为与启动", rows: [top, random, launch])

        return sectionStack([appearanceCard, behaviorCard])
    }

    private func buildBatterySection(_ prefs: Preferences) -> NSView {
        let toggle = GlassSwitchControl(
            title: "菜单栏显示设备电量",
            subtitle: "在顶部菜单栏鱼形图标下方实时显示所选设备百分比",
            on: prefs.showMouseBattery,
            target: self,
            action: #selector(toggleMouseBattery(_:))
        )
        mouseBatteryToggle = toggle

        let lowAlert = GlassSwitchControl(
            title: "所有已连接设备电量 ≤30% 时通知",
            subtitle: "不限于菜单栏选中设备，任一已连接外设低电量都会提醒",
            on: prefs.lowBatteryAlertEnabled,
            target: self,
            action: #selector(toggleLowBatteryAlert(_:))
        )
        lowBatteryAlertToggle = lowAlert

        let switchCard = glassSectionCard(title: "监控与通知", rows: [toggle, lowAlert])

        let selectedName = GlassUI.label(prefs.batteryDeviceName ?? "MCHOSE A5 Pro Max", size: 14, weight: .semibold)
        selectedName.lineBreakMode = .byTruncatingMiddle
        batterySelectionLabel = selectedName

        let manageBtn = GlassPillButton(
            title: "选择 / 连接设备…",
            symbol: "slider.horizontal.3",
            tone: .accent,
            height: 28,
            target: self,
            action: #selector(manageBattery)
        )

        let deviceSummaryRow = GlassUI.hStack([
            GlassIconWell(symbol: "battery.100percent.bolt", diameter: 40, tint: .controlAccentColor),
            GlassUI.vStack([
                GlassUI.label("菜单栏当前设备", size: 11, color: .secondaryLabelColor),
                selectedName
            ], spacing: 2),
            GlassUI.spacer(),
            manageBtn
        ], spacing: 12)

        let hint = GlassUI.label(
            "支持鼠标、蓝牙键盘、手柄与耳机；电量以设备实际提供为准，所有已连接设备降至 30% 及以下时自动提醒。",
            size: 11, color: .secondaryLabelColor
        )
        hint.maximumNumberOfLines = 2
        hint.lineBreakMode = .byWordWrapping

        let deviceCard = glassSectionCard(title: "菜单栏展示设备", rows: [deviceSummaryRow, hint], addDividers: true)
        return sectionStack([switchCard, deviceCard])
    }

    private func buildAntigravitySection(_ prefs: Preferences) -> NSView {
        agActionButtons.removeAll()

        // 1. 账号列表与快捷切换卡片
        let accountsStack = NSStackView()
        accountsStack.orientation = .vertical
        accountsStack.alignment = .leading
        accountsStack.spacing = 10
        accountsStack.translatesAutoresizingMaskIntoConstraints = false
        agAccountsStack = accountsStack

        let launchAppBtn = GlassPillButton(title: "启动 Antigravity", symbol: "play.fill", tone: .accent,
                                           height: 27, target: self, action: #selector(antigravityLaunchAppTapped))
        let launchIDEBtn = GlassPillButton(title: "启动 IDE", symbol: "play", tone: .glass,
                                           height: 27, target: self, action: #selector(antigravityLaunchIDETapped))
        let loginBtn = GlassPillButton(title: "添加账号", symbol: "person.badge.plus", tone: .glass,
                                       height: 27, target: self, action: #selector(antigravityLoginTapped))
        let restoreBtn = GlassPillButton(title: "恢复登录", symbol: "key.fill", tone: .glass,
                                         height: 27, target: self, action: #selector(antigravityRestoreTapped))
        let refreshBtn = GlassPillButton(title: "刷新", symbol: "arrow.clockwise", tone: .glass,
                                         height: 27, target: self, action: #selector(antigravityRefreshTapped))
        agActionButtons.append(contentsOf: [loginBtn, restoreBtn, refreshBtn])

        var actionButtons: [NSView] = [launchAppBtn]
        if AntigravityAccountManager.resolveHostAppURL(for: .ide) != nil {
            actionButtons.append(launchIDEBtn)
        }
        actionButtons.append(contentsOf: [loginBtn, restoreBtn, refreshBtn, GlassUI.spacer()])
        let actionRow = GlassUI.hStack(actionButtons, spacing: 7)

        let statusLabel = GlassUI.label("", size: 11.5, color: .secondaryLabelColor)
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.isHidden = true
        agStatusLabel = statusLabel

        let accountsCard = glassSectionCard(
            title: "已保存账号与快捷切换（不查询额度）",
            rows: [accountsStack, actionRow, statusLabel],
            addDividers: true
        )

        // 2. 防掉登与本地凭证保留卡片
        let keepLogin = GlassSwitchControl(
            title: "打开 Antigravity 时自动保持登录凭证",
            subtitle: "监听 Antigravity App / IDE 启动与系统唤醒，自动注入记住的账号凭证，避免反复重新登录",
            on: prefs.antigravityKeepLoginEnabled,
            target: self,
            action: #selector(toggleAGKeepLogin(_:))
        )
        agKeepLoginToggle = keepLogin

        let autoBackup = GlassSwitchControl(
            title: "在 LuckyPet 本地自动保留凭证备份",
            subtitle: "以仅本人可读权限（0600）保存凭证快照，本地账号库清空时可自动恢复",
            on: prefs.antigravityAutoBackupCredentials,
            target: self,
            action: #selector(toggleAGAutoBackup(_:))
        )
        agAutoBackupToggle = autoBackup

        let bubbleToggle = GlassSwitchControl(
            title: "切号或自动恢复登录时桌宠气泡提示",
            subtitle: "切换完成或自动补录登录凭证时由桌宠弹出简短反馈",
            on: prefs.antigravityShowBubbleOnSwitch,
            target: self,
            action: #selector(toggleAGBubble(_:))
        )
        agBubbleToggle = bubbleToggle

        agTargetButtons.removeAll()
        let selectedTarget = AntigravitySwitchTarget(rawValue: prefs.antigravitySwitchTarget) ?? .all
        var targetViews: [NSView] = [GlassUI.label("切号同步目标", size: 12.5, color: .secondaryLabelColor), GlassUI.spacer()]
        for target in AntigravitySwitchTarget.allCases {
            let btn = GlassPillButton(
                title: target.shortTitle,
                tone: target == selectedTarget ? .accent : .glass,
                height: 24,
                target: self,
                action: #selector(antigravityTargetTapped(_:))
            )
            btn.identifier = NSUserInterfaceItemIdentifier(target.rawValue)
            agTargetButtons[target] = btn
            targetViews.append(btn)
        }
        let targetRow = GlassUI.hStack(targetViews, spacing: 6)

        let backupStatus = GlassUI.label("尚未创建本地凭证备份", size: 11, color: .secondaryLabelColor)
        backupStatus.maximumNumberOfLines = 2
        backupStatus.lineBreakMode = .byWordWrapping
        agBackupStatusLabel = backupStatus

        let backupNowBtn = GlassPillButton(title: "立即备份", symbol: "externaldrive.badge.plus", tone: .glass,
                                           height: 25, target: self, action: #selector(antigravityBackupTapped))
        let restoreBackupBtn = GlassPillButton(title: "从备份恢复", symbol: "arrow.uturn.backward.circle", tone: .glass,
                                               height: 25, target: self, action: #selector(antigravityRestoreBackupTapped))
        agActionButtons.append(contentsOf: [backupNowBtn, restoreBackupBtn])
        let backupRow = GlassUI.hStack([backupStatus, GlassUI.spacer(), backupNowBtn, restoreBackupBtn], spacing: 8)

        let keepCard = glassSectionCard(
            title: "凭证保留与防掉登",
            rows: [keepLogin, autoBackup, bubbleToggle, targetRow, backupRow],
            addDividers: true
        )

        // 3. AM 零后台驻留与 CLI 配置卡片
        let bgBadge = GlassBadgeView()
        bgBadge.configure(text: "AM 零后台运行", color: .systemGreen, showsDot: true)
        agAMBgBadge = bgBadge

        let stopBgBtn = GlassPillButton(title: "停止 AM 后台并关轮询", symbol: "stop.circle", tone: .glass,
                                        height: 25, target: self, action: #selector(antigravityStopBgTapped))
        let bgHeaderRow = GlassUI.hStack([
            GlassUI.vStack([
                GlassUI.label("Antigravity Manager 运行模式", size: 13),
                GlassUI.label("LuckyPet 仅按需短时调用 am CLI，执行完立即退出，不挂后台", size: 11, color: .secondaryLabelColor)
            ], spacing: 2),
            GlassUI.spacer(),
            bgBadge,
            stopBgBtn
        ], spacing: 8)

        let disableBgToggle = GlassSwitchControl(
            title: "自动关闭 AM 托盘常驻与额度轮询",
            subtitle: "写入 am 配置关闭 tray、close-to-tray、quota-polling 与 auto-switch",
            on: prefs.antigravityDisableAMBackground,
            target: self,
            action: #selector(toggleAGDisableAMBg(_:))
        )
        agDisableAMBgToggle = disableBgToggle

        let pathLbl = GlassUI.label("正在探测 am 路径…", size: 11, color: .secondaryLabelColor)
        pathLbl.lineBreakMode = .byTruncatingMiddle
        agCLIPathLabel = pathLbl

        let pickBtn = GlassPillButton(title: "选择 am…", tone: .glass, height: 24,
                                      target: self, action: #selector(antigravityChooseCLITapped))
        let autoDetectBtn = GlassPillButton(title: "自动探测", tone: .subtle, height: 24,
                                            target: self, action: #selector(antigravityResetCLITapped))
        let cliRow = GlassUI.hStack([
            GlassUI.vStack([GlassUI.label("am CLI 路径", size: 12), pathLbl], spacing: 2),
            GlassUI.spacer(),
            pickBtn,
            autoDetectBtn
        ], spacing: 6)

        let cliCard = glassSectionCard(
            title: "零后台与 CLI 设置",
            rows: [bgHeaderRow, disableBgToggle, cliRow],
            addDividers: true
        )

        updateAntigravitySection()
        return sectionStack([accountsCard, keepCard, cliCard])
    }

    private func buildGeminiSection(_ prefs: Preferences) -> NSView {
        geminiActionButtons.removeAll()

        let profilesStack = NSStackView()
        profilesStack.orientation = .vertical
        profilesStack.alignment = .leading
        profilesStack.spacing = 10
        profilesStack.translatesAutoresizingMaskIntoConstraints = false
        geminiProfilesStack = profilesStack

        let launchBtn = GlassPillButton(title: "启动 Gemini", symbol: "play.fill", tone: .accent,
                                        height: 27, target: self, action: #selector(geminiLaunchTapped))
        let newSlotBtn = GlassPillButton(title: "新增槽位登录", symbol: "person.badge.plus", tone: .glass,
                                         height: 27, target: self, action: #selector(geminiCreateSlotTapped))
        let restoreBtn = GlassPillButton(title: "恢复当前凭证", symbol: "key.fill", tone: .glass,
                                         height: 27, target: self, action: #selector(geminiRestoreActiveTapped))
        let refreshBtn = GlassPillButton(title: "刷新", symbol: "arrow.clockwise", tone: .glass,
                                         height: 27, target: self, action: #selector(geminiRefreshTapped))
        geminiActionButtons.append(contentsOf: [launchBtn, newSlotBtn, restoreBtn, refreshBtn])

        let actionRow = GlassUI.hStack([launchBtn, newSlotBtn, restoreBtn, refreshBtn, GlassUI.spacer()], spacing: 7)

        let statusLbl = GlassUI.label("", size: 11.5, color: .secondaryLabelColor)
        statusLbl.maximumNumberOfLines = 2
        statusLbl.lineBreakMode = .byWordWrapping
        statusLbl.isHidden = true
        geminiStatusLabel = statusLbl

        let profilesCard = glassSectionCard(
            title: "已识别账号槽位与快捷切号（零钥匙串弹窗 · 不查额度）",
            rows: [profilesStack, actionRow, statusLbl],
            addDividers: true
        )

        let keepToggle = GlassSwitchControl(
            title: "启动 Gemini 时自动校验并恢复凭证快照",
            subtitle: "当槽位 auth 文件或 account_config 丢失时，自动从本地快照还原，避免重新登录",
            on: prefs.geminiKeepLoginEnabled,
            target: self,
            action: #selector(toggleGeminiKeepLogin(_:))
        )
        geminiKeepLoginToggle = keepToggle

        let backupToggle = GlassSwitchControl(
            title: "本地自动保留 auth 凭证快照（0600 权限）",
            subtitle: "Gemini 退出或切换槽位时自动保存最新加密凭证快照，完全不读取 macOS 钥匙串",
            on: prefs.geminiAutoBackupSnapshots,
            target: self,
            action: #selector(toggleGeminiAutoBackup(_:))
        )
        geminiAutoBackupToggle = backupToggle

        let bubbleToggle = GlassSwitchControl(
            title: "切号或恢复凭证时桌宠气泡提示",
            subtitle: "切换槽位、新增槽位或自动恢复快照时弹出简短反馈",
            on: prefs.geminiShowBubbleOnSwitch,
            target: self,
            action: #selector(toggleGeminiBubble(_:))
        )
        geminiBubbleToggle = bubbleToggle

        let backupStatus = GlassUI.label("尚未生成本地快照", size: 11, color: .secondaryLabelColor)
        backupStatus.maximumNumberOfLines = 2
        backupStatus.lineBreakMode = .byWordWrapping
        geminiBackupStatusLabel = backupStatus

        let backupNowBtn = GlassPillButton(title: "立即备份全部槽位", symbol: "externaldrive.badge.plus", tone: .glass,
                                           height: 25, target: self, action: #selector(geminiBackupAllTapped))
        geminiActionButtons.append(backupNowBtn)
        let backupRow = GlassUI.hStack([backupStatus, GlassUI.spacer(), backupNowBtn], spacing: 8)

        let tip = GlassUI.label(
            "说明：每个槽位（user1、user2…）对应 Gemini.app 内一个独立账号；你可以点击「改名」为各槽位设置易记昵称，点击「新增槽位登录」开辟新槽位时不会影响已有账号。",
            size: 11, color: .secondaryLabelColor
        )
        tip.maximumNumberOfLines = 3
        tip.lineBreakMode = .byWordWrapping

        let protectionCard = glassSectionCard(
            title: "防掉登与快照保护",
            rows: [keepToggle, backupToggle, bubbleToggle, backupRow, tip],
            addDividers: true
        )

        updateGeminiSection()
        return sectionStack([profilesCard, protectionCard])
    }

    private func buildAboutSection() -> NSView {
        let privacyBadge = GlassBadgeView()
        privacyBadge.configure(text: "本地常驻 · 零 AM 后台", color: .systemGreen, showsDot: true)

        let heroRow = GlassUI.hStack([
            LuckyPetBrandBadge(size: 48),
            GlassUI.vStack([
                GlassUI.label("LuckyPet", size: 17, weight: .semibold),
                GlassUI.label("版本 \(appVersion()) · 原生 macOS 桌宠、外设电量与账号凭证助手", size: 12, color: .secondaryLabelColor)
            ], spacing: 3),
            GlassUI.spacer(),
            privacyBadge
        ], spacing: 14)

        let heroCard = glassSectionCard(rows: [heroRow], addDividers: false)

        let credit1 = GlassUI.label("动画素材来自开源项目 MerZlin/dsh-pet-indesktop（MIT 许可）", size: 12, color: .secondaryLabelColor)
        let credit2 = GlassUI.label("角色形象「LuckyPet」源自社区创作；所有配置与数据均保存在本地应用支持目录中。", size: 12, color: .secondaryLabelColor)
        credit2.maximumNumberOfLines = 2
        credit2.lineBreakMode = .byWordWrapping

        let openDirBtn = GlassPillButton(title: "打开配置目录", symbol: "folder", tone: .glass,
                                         height: 28, target: self, action: #selector(doOpenConfigDir))
        let quitBtn = GlassPillButton(title: "退出桌宠", symbol: "power", tone: .danger,
                                      height: 28, target: self, action: #selector(doQuit))
        let actionRow = GlassUI.hStack([openDirBtn, quitBtn, GlassUI.spacer()], spacing: 10)

        let infoCard = glassSectionCard(title: "致谢与数据", rows: [credit1, credit2, actionRow], addDividers: true)
        return sectionStack([heroCard, infoCard])
    }

    // MARK: - 状态同步

    private func syncControls(from prefs: Preferences) {
        reminderToggle?.state = prefs.reminderEnabled ? .on : .off
        reminderToggle?.needsDisplay = true
        intervalBadge?.configure(text: "\(prefs.intervalMinutes) 分钟", color: .controlAccentColor, showsDot: false)
        intervalStepper?.integerValue = prefs.intervalMinutes
        updateQuickIntervalHighlights(prefs.intervalMinutes)

        if let tv = messagesTextView {
            let joined = prefs.reminderMessages.joined(separator: "\n")
            if tv.string != joined { tv.string = joined }
        }

        quietToggle?.state = prefs.quietHoursEnabled ? .on : .off
        quietToggle?.needsDisplay = true
        quietStartPicker?.dateValue = Self.timeToDate(prefs.quietStart)
        quietEndPicker?.dateValue = Self.timeToDate(prefs.quietEnd)

        nightToggle?.state = prefs.nightSilenceEnabled ? .on : .off
        nightToggle?.needsDisplay = true
        nightStartPicker?.dateValue = Self.timeToDate(prefs.nightStart)
        nightEndPicker?.dateValue = Self.timeToDate(prefs.nightEnd)

        notificationToggle?.state = prefs.showSystemNotification ? .on : .off
        notificationToggle?.needsDisplay = true
        soundToggle?.state = prefs.playSound ? .on : .off
        soundToggle?.needsDisplay = true
        breakBadge?.configure(text: "\(prefs.breakSeconds) 秒", color: .controlAccentColor, showsDot: false)
        breakStepper?.integerValue = prefs.breakSeconds

        updatePetVisibility(hidden: petHidden)
        reloadDisplays(selectedDisplayID: prefs.preferredDisplayID)
        scaleSlider?.doubleValue = prefs.petScale
        let pct = Int(round(prefs.petScale * 100))
        scaleBadge?.configure(text: "\(pct)%", color: .controlAccentColor, showsDot: false)
        updateQuickScaleHighlights(pct)

        alwaysOnTopToggle?.state = prefs.alwaysOnTop ? .on : .off
        alwaysOnTopToggle?.needsDisplay = true
        randomActionsToggle?.state = prefs.randomActionsEnabled ? .on : .off
        randomActionsToggle?.needsDisplay = true
        launchAtLoginToggle?.state = prefs.launchAtLogin ? .on : .off
        launchAtLoginToggle?.needsDisplay = true

        mouseBatteryToggle?.state = prefs.showMouseBattery ? .on : .off
        mouseBatteryToggle?.needsDisplay = true
        lowBatteryAlertToggle?.state = prefs.lowBatteryAlertEnabled ? .on : .off
        lowBatteryAlertToggle?.needsDisplay = true
        batterySelectionLabel?.stringValue = prefs.batteryDeviceName ?? "MCHOSE A5 Pro Max"

        agKeepLoginToggle?.state = prefs.antigravityKeepLoginEnabled ? .on : .off
        agKeepLoginToggle?.needsDisplay = true
        agAutoBackupToggle?.state = prefs.antigravityAutoBackupCredentials ? .on : .off
        agAutoBackupToggle?.needsDisplay = true
        agBubbleToggle?.state = prefs.antigravityShowBubbleOnSwitch ? .on : .off
        agBubbleToggle?.needsDisplay = true
        agDisableAMBgToggle?.state = prefs.antigravityDisableAMBackground ? .on : .off
        agDisableAMBgToggle?.needsDisplay = true
        let target = AntigravitySwitchTarget(rawValue: prefs.antigravitySwitchTarget) ?? .all
        for (t, btn) in agTargetButtons {
            btn.tone = (t == target) ? .accent : .glass
        }
        updateAntigravitySection()

        geminiKeepLoginToggle?.state = prefs.geminiKeepLoginEnabled ? .on : .off
        geminiKeepLoginToggle?.needsDisplay = true
        geminiAutoBackupToggle?.state = prefs.geminiAutoBackupSnapshots ? .on : .off
        geminiAutoBackupToggle?.needsDisplay = true
        geminiBubbleToggle?.state = prefs.geminiShowBubbleOnSwitch ? .on : .off
        geminiBubbleToggle?.needsDisplay = true
        updateGeminiSection()
    }

    private func reloadDisplays(selectedDisplayID: UInt32?) {
        guard let popup = displayPopup else { return }
        popup.removeAllItems()
        popup.addItem(withTitle: "跟随桌宠当前屏幕")
        popup.item(at: 0)?.representedObject = NSNull()

        let screens = NSScreen.screens.sorted { lhs, rhs in
            (PetWindow.displayID(for: lhs) ?? 0) < (PetWindow.displayID(for: rhs) ?? 0)
        }
        let mainDisplayID = PetWindow.displayID(for: NSScreen.main)
        for screen in screens {
            guard let displayID = PetWindow.displayID(for: screen) else { continue }
            let title = displayID == mainDisplayID
                ? "主显示器 · \(screen.localizedName)"
                : screen.localizedName
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = NSNumber(value: displayID)
        }
        if let preferred = selectedDisplayID,
           let index = popup.itemArray.firstIndex(where: {
               ($0.representedObject as? NSNumber)?.uint32Value == preferred
           }) {
            popup.selectItem(at: index)
        } else {
            popup.selectItem(at: 0)
        }
    }

    private func updateQuickIntervalHighlights(_ minutes: Int) {
        for (m, btn) in quickIntervalButtons {
            btn.tone = (m == minutes) ? .accent : .glass
        }
    }

    private func updateQuickScaleHighlights(_ percent: Int) {
        for (p, btn) in quickScaleButtons {
            btn.tone = abs(p - percent) <= 2 ? .accent : .glass
        }
    }

    private func appVersion() -> String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.5.3"
    }

    // MARK: - 动作

    private func commit(_ mutate: (inout Preferences) -> Void) {
        guard var p = prefs else { return }
        mutate(&p)
        prefs = p
        p.save()
        onChange?(p)
    }

    @objc private func sidebarTapped(_ sender: NSButton) {
        guard let sec = Section(rawValue: sender.tag) else { return }
        selectSection(sec)
    }

    @objc private func toggleReminder(_ b: NSButton) { commit { $0.reminderEnabled = (b.state == .on) } }
    @objc private func toggleQuiet(_ b: NSButton) { commit { $0.quietHoursEnabled = (b.state == .on) } }
    @objc private func toggleNight(_ b: NSButton) { commit { $0.nightSilenceEnabled = (b.state == .on) } }
    @objc private func toggleNotification(_ b: NSButton) { commit { $0.showSystemNotification = (b.state == .on) } }
    @objc private func toggleSound(_ b: NSButton) { commit { $0.playSound = (b.state == .on) } }
    @objc private func toggleTop(_ b: NSButton) { commit { $0.alwaysOnTop = (b.state == .on) } }
    @objc private func toggleRandom(_ b: NSButton) { commit { $0.randomActionsEnabled = (b.state == .on) } }
    @objc private func toggleMouseBattery(_ b: NSButton) { commit { $0.showMouseBattery = (b.state == .on) } }
    @objc private func toggleLowBatteryAlert(_ b: NSButton) { commit { $0.lowBatteryAlertEnabled = (b.state == .on) } }
    @objc private func toggleLaunch(_ b: NSButton) { commit { $0.launchAtLogin = (b.state == .on) } }
    @objc private func toggleAGKeepLogin(_ b: NSButton) { commit { $0.antigravityKeepLoginEnabled = (b.state == .on) } }
    @objc private func toggleAGAutoBackup(_ b: NSButton) { commit { $0.antigravityAutoBackupCredentials = (b.state == .on) } }
    @objc private func toggleAGBubble(_ b: NSButton) { commit { $0.antigravityShowBubbleOnSwitch = (b.state == .on) } }
    @objc private func toggleAGDisableAMBg(_ b: NSButton) {
        let on = (b.state == .on)
        commit { $0.antigravityDisableAMBackground = on }
        if on { onAntigravityStopAMBackground?() }
    }

    @objc private func antigravityTargetTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let target = AntigravitySwitchTarget(rawValue: raw) else { return }
        for (t, btn) in agTargetButtons {
            btn.tone = (t == target) ? .accent : .glass
        }
        commit { $0.antigravitySwitchTarget = target.rawValue }
    }

    @objc private func antigravitySwitchTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let account = agAccountIndex[id] else { return }
        onAntigravitySwitch?(account)
    }

    @objc private func antigravityLaunchAppTapped() { onAntigravityLaunch?(.app) }
    @objc private func antigravityLaunchIDETapped() { onAntigravityLaunch?(.ide) }
    @objc private func antigravityRefreshTapped() { onAntigravityRefresh?() }
    @objc private func antigravityRestoreTapped() { onAntigravityRestore?() }
    @objc private func antigravityLoginTapped() { onAntigravityLogin?() }
    @objc private func antigravityBackupTapped() { onAntigravityBackup?() }
    @objc private func antigravityRestoreBackupTapped() { onAntigravityRestoreBackup?() }
    @objc private func antigravityStopBgTapped() { onAntigravityStopAMBackground?() }

    @objc private func antigravityChooseCLITapped() {
        let panel = NSOpenPanel()
        panel.title = "选择 am 可执行文件或 Antigravity Manager.app"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            commit { $0.antigravityCLIPath = url.path }
        }
    }

    @objc private func antigravityResetCLITapped() {
        commit { $0.antigravityCLIPath = "" }
    }

    @objc private func toggleGeminiKeepLogin(_ b: NSButton) { commit { $0.geminiKeepLoginEnabled = (b.state == .on) } }
    @objc private func toggleGeminiAutoBackup(_ b: NSButton) { commit { $0.geminiAutoBackupSnapshots = (b.state == .on) } }
    @objc private func toggleGeminiBubble(_ b: NSButton) { commit { $0.geminiShowBubbleOnSwitch = (b.state == .on) } }

    @objc private func geminiSwitchTapped(_ sender: NSButton) {
        guard let alias = sender.identifier?.rawValue else { return }
        onGeminiSwitch?(alias)
    }

    @objc private func geminiRenameTapped(_ sender: NSButton) {
        guard let alias = sender.identifier?.rawValue else { return }
        let current = prefs?.geminiProfileLabels[alias] ?? ""
        let alert = NSAlert()
        alert.messageText = "设置槽位备注（\(alias)）"
        alert.informativeText = "例如填写「主号」「工作号」或邮箱前缀；留空则恢复默认名称。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = current
        field.placeholderString = "例如：主号"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        if alert.runModal() == .alertFirstButtonReturn {
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            commit { p in
                if trimmed.isEmpty {
                    p.geminiProfileLabels.removeValue(forKey: alias)
                } else {
                    p.geminiProfileLabels[alias] = trimmed
                }
            }
        }
    }

    @objc private func geminiLaunchTapped() { onGeminiLaunch?() }
    @objc private func geminiCreateSlotTapped() { onGeminiCreateSlot?() }
    @objc private func geminiRestoreActiveTapped() { onGeminiRestoreActive?() }
    @objc private func geminiRefreshTapped() { onGeminiRefresh?() }
    @objc private func geminiBackupAllTapped() { onGeminiBackupAll?() }

    @objc private func stepperChanged(_ s: NSStepper) {
        let v = max(1, min(240, s.integerValue))
        intervalBadge?.configure(text: "\(v) 分钟", color: .controlAccentColor, showsDot: false)
        updateQuickIntervalHighlights(v)
        commit { $0.intervalMinutes = v }
    }

    @objc private func quickInterval(_ b: NSButton) {
        let v = b.tag
        intervalStepper?.integerValue = v
        intervalBadge?.configure(text: "\(v) 分钟", color: .controlAccentColor, showsDot: false)
        updateQuickIntervalHighlights(v)
        commit { $0.intervalMinutes = v }
    }

    @objc private func breakChanged(_ s: NSStepper) {
        let v = s.integerValue
        breakBadge?.configure(text: "\(v) 秒", color: .controlAccentColor, showsDot: false)
        commit { $0.breakSeconds = v }
    }

    @objc private func scaleChanged(_ s: NSSlider) {
        let v = (s.doubleValue * 100).rounded() / 100
        let pct = Int(round(v * 100))
        scaleBadge?.configure(text: "\(pct)%", color: .controlAccentColor, showsDot: false)
        updateQuickScaleHighlights(pct)
        commit { $0.petScale = v }
    }

    @objc private func quickScale(_ b: NSButton) {
        let pct = b.tag
        let v = Double(pct) / 100.0
        scaleSlider?.doubleValue = v
        scaleBadge?.configure(text: "\(pct)%", color: .controlAccentColor, showsDot: false)
        updateQuickScaleHighlights(pct)
        commit { $0.petScale = v }
    }

    @objc private func displayChanged(_ p: NSPopUpButton) {
        let id = (p.selectedItem?.representedObject as? NSNumber)?.uint32Value
        commit { $0.preferredDisplayID = id }
    }

    @objc private func timeChanged(_ p: NSDatePicker) {
        let s = Self.dateToTime(p.dateValue)
        if p === quietStartPicker { commit { $0.quietStart = s } }
        else if p === quietEndPicker { commit { $0.quietEnd = s } }
        else if p === nightStartPicker { commit { $0.nightStart = s } }
        else if p === nightEndPicker { commit { $0.nightEnd = s } }
    }

    @objc private func restoreMessages() {
        let d = defaultReminderMessages
        messagesTextView?.string = d.joined(separator: "\n")
        commit { $0.reminderMessages = d }
    }

    @objc private func manageBattery() { onManageBattery?() }
    @objc private func togglePetVisibilityTapped() { onTogglePetVisibility?() }
    @objc private func doFireNow() { onFireNow?() }
    @objc private func doQuit() { onQuit?() }
    @objc private func doClose() { window?.close() }
    @objc private func doOpenConfigDir() {
        NSWorkspace.shared.open(Preferences.storePath.deletingLastPathComponent())
    }

    private static func timeToDate(_ hhmm: String) -> Date {
        let mins = Preferences.minutes(from: hhmm) ?? 0
        var c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        c.hour = mins / 60
        c.minute = mins % 60
        return Calendar.current.date(from: c) ?? Date()
    }

    private static func dateToTime(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

extension SettingsWindowController: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        guard let tv = messagesTextView else { return }
        let lines = tv.string.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        commit { $0.reminderMessages = lines.isEmpty ? defaultReminderMessages : lines }
    }
}
