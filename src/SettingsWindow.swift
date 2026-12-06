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
        case about

        var title: String {
            switch self {
            case .reminder: return "提醒节奏"
            case .quiet: return "免打扰时段"
            case .delivery: return "提醒方式"
            case .pet: return "桌宠外观"
            case .battery: return "设备与电量"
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
            case .about: return "完全本地运行，不联网、不上传任何隐私数据"
            }
        }

        var symbol: String {
            switch self {
            case .reminder: return "bell.badge"
            case .quiet: return "moon.zzz"
            case .delivery: return "sparkles"
            case .pet: return "fish"
            case .battery: return "battery.75percent"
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
    var onEnterBatterySection: (() -> Void)?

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
            ("桌宠与外设", [.pet, .battery]),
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

        let appearanceCard = glassSectionCard(title: "显示与尺寸", rows: [displayRow, sliderRow, scalePresetsRow])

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

    private func buildAboutSection() -> NSView {
        let privacyBadge = GlassBadgeView()
        privacyBadge.configure(text: "纯本地运行 · 不联网", color: .systemGreen, showsDot: true)

        let heroRow = GlassUI.hStack([
            LuckyPetBrandBadge(size: 48),
            GlassUI.vStack([
                GlassUI.label("LuckyPet", size: 17, weight: .semibold),
                GlassUI.label("版本 \(appVersion()) · 原生 macOS 桌宠与外设电量助手", size: 12, color: .secondaryLabelColor)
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
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.4.1"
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
