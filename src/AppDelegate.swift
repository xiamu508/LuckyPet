import Cocoa
import AVFoundation
import UserNotifications
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {

    private var pet: PetWindow!
    private var library: ClipLibrary!
    private var prefs: Preferences!
    private var reminder: ReminderEngine!
    private var settings: SettingsWindowController!

    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var statusPopover: StatusPopoverController?
    private let mouseBattery = MouseBatteryMonitor()
    private let keyboardBattery: MouseBatteryMonitor = {
        let service = MCHOSEKeyboardBatteryService()
        return MouseBatteryMonitor { service.readBattery(completion: $0) }
    }()
    private lazy var deviceBattery = DeviceBatteryMonitor(mouse: mouseBattery, keyboard: keyboardBattery, bluetooth: BluetoothBatteryService())
    private var batteryDevicesWindow: BatteryDevicesWindowController?
    private let antigravity = AntigravityAccountManager()
    private let gemini = GeminiDesktopAccountManager()
    private var idleTimer: Timer?
    private var hidePet = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var spaceSyncToken = 0

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        prefs = Preferences.load()
        library = ClipLibrary.load()
        settings = SettingsWindowController()

        pet = PetWindow(library: library, prefs: prefs)
        pet.restorePosition()
        if let displayID = prefs.preferredDisplayID {
            _ = pet.moveToDisplay(displayID)
        }
        pet.presentOnActiveSpace(forceReattach: true)
        pet.playIdle()

        if let testDirectory = ProcessInfo.processInfo.environment["PET_RENDER_TEST_DIR"] {
            runRenderTest(directory: URL(fileURLWithPath: testDirectory, isDirectory: true))
            return
        }

        pet.onClicked = { [weak self] point in
            guard let self else { return }
            self.pet.playClick()
            let text = self.prefs.clickMessages.randomElement() ?? "喵？"
            self.pet.showBubble(text: text, duration: 8)
        }
        pet.onRightClicked = { [weak self] point in
            self?.popUpPetMenu(at: point)
        }

        reminder = ReminderEngine(prefs: prefs)
        reminder.onFire = { [weak self] text in
            self?.deliverReminder(text)
        }
        reminder.start()

        requestNotificationPermission()
        buildStatusItem()
        deviceBattery.onChange = { [weak self] in
            self?.updateStatusIcon()
            self?.batteryDevicesWindow?.update()
            if self?.statusPopover?.isShown == true { self?.statusPopover?.refresh() }
        }
        deviceBattery.onLowBatteryAlerts = { [weak self] alerts in
            self?.deliverLowBatteryAlerts(alerts)
        }
        deviceBattery.configure(enabled: prefs.showMouseBattery, selectedID: prefs.batteryDeviceID,
                                selectedName: prefs.batteryDeviceName,
                                lowBatteryAlertEnabled: prefs.lowBatteryAlertEnabled)
        settings.onManageBattery = { [weak self] in self?.actionManageBattery() }
        settings.onTogglePetVisibility = { [weak self] in self?.actionToggleVisible() }
        settings.onEnterBatterySection = { [weak self] in self?.deviceBattery.refresh() }
        wireAntigravity()
        wireGemini()
        scheduleIdleActions()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        installSpaceAndWakeObservers()

        if ProcessInfo.processInfo.environment["PET_SELFTEST"] == "1" {
            runSelfTest()
        }
    }

    /// 隔离的原生视频渲染自检；不启动提醒、不请求通知权限。
    private func runRenderTest(directory: URL) {
        var observations: [[String: Any]] = []
        var releasedOrigins: [String: NSPoint] = [:]
        let longReminder = "已经坐了好久啦，起来站一会儿嘛喵～（动作：双手扶桌，原地踮脚10次，再慢慢站直）"
        var selectionPrefs = Preferences()
        selectionPrefs.reminderMessages = ["第一条提醒\n第二条提醒\r\n第三条提醒", "  "]
        let selectionEngine = ReminderEngine(prefs: selectionPrefs)
        var selectedMessages: [String] = []
        selectionEngine.onFire = { selectedMessages.append($0) }
        for _ in 0..<20 { selectionEngine.fireNow() }
        let singleReminderPerFire = selectedMessages.count == 20 && selectedMessages.allSatisfy {
            ["第一条提醒", "第二条提醒", "第三条提醒"].contains($0)
        }
        selectionEngine.prefs.reminderMessages = ["", " \n\r\n "]
        selectionEngine.fireNow()
        let blankMessagesUseFallback = selectedMessages.count == 21 &&
            selectedMessages.last == "该起来活动一下啦喵～"
        func record(_ phase: String) {
            var data = pet.renderDiagnostics
            data["phase"] = phase
            data["positionStable"] = releasedOrigins[phase].map {
                abs(self.pet.frame.minX - $0.x) < 1 && abs(self.pet.frame.minY - $0.y) < 1
            } ?? true
            // 连续缩放时 WindowServer 的尺寸可能滞后一帧；仍检查真实窗口完整容纳角色和气泡。
            data["serverGeometryValid"] = (data["serverMatchesFrame"] as? Bool == true) ||
                (phase == "reminder-intro" && (data["petInsideServerWindow"] as? Bool == true) &&
                 (data["bubbleInsideServerWindow"] as? Bool == true))
            data["atRequestedBoundary"] = true
            if phase.hasPrefix("release-") {
                let body = self.pet.visiblePetFrame
                let center = NSPoint(x: body.midX, y: body.midY)
                if let visible = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame {
                    data["atRequestedBoundary"] =
                        (!phase.contains("left") || abs(body.minX - visible.minX) < 1) &&
                        (!phase.contains("right") || abs(body.maxX - visible.maxX) < 1) &&
                        (!phase.contains("top") || abs(body.maxY - visible.maxY) < 1) &&
                        (!phase.contains("bottom") || abs(body.minY - visible.minY) < 1)
                } else {
                    data["atRequestedBoundary"] = false
                }
            }
            observations.append(data)
            if self.pet.isBubbleVisible {
                self.pet.saveRenderPreview(to: directory.appendingPathComponent("\(phase).png"))
            }
            NSLog("[RenderTest] %@ %@", phase, String(describing: data))
        }
        func dragAndRelease(at origin: NSPoint) {
            let start = NSPoint(x: self.pet.frame.midX,
                                y: self.pet.frame.minY + 164 * CGFloat(self.pet.prefs.petScale))
            let delta = NSPoint(x: origin.x - self.pet.frame.minX, y: origin.y - self.pet.frame.minY)
            let end = NSPoint(x: start.x + delta.x, y: start.y + delta.y)
            let timestamp = ProcessInfo.processInfo.systemUptime
            let duration = Double(max(abs(delta.x), abs(delta.y))) / 100 + 0.1
            func event(_ type: NSEvent.EventType, at point: NSPoint, time: Double) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: self.pet.convertPoint(fromScreen: point),
                                  modifierFlags: [], timestamp: time, windowNumber: self.pet.windowNumber,
                                  context: nil, eventNumber: 0, clickCount: 1,
                                  pressure: type == .leftMouseUp ? 0 : 1)!
            }
            self.pet.mouseDown(with: event(.leftMouseDown, at: start, time: timestamp))
            self.pet.mouseDragged(with: event(.leftMouseDragged, at: end, time: timestamp + duration))
            self.pet.mouseUp(with: event(.leftMouseUp, at: end, time: timestamp + duration + 0.1))
        }
        var checks: [(Double, () -> Void)] = [
            (1, { record("idle") }),
            (2, {
                self.pet.applyScale(0.45)
                if let visible = (self.pet.screen ?? NSScreen.main)?.visibleFrame {
                    self.pet.setFrameOrigin(NSPoint(x: visible.midX - self.pet.frame.width / 2,
                                                    y: visible.minY + 40))
                }
                self.pet.showBubble(text: longReminder, duration: 10, emphasize: true)
            }),
            (3, { record("small"); self.pet.applyScale(0.95) }),
            (4, { record("large"); self.pet.applyScale(0.35) }),
            (4.7, { record("bubble-smallest"); self.pet.applyScale(0.25) }),
            (5.4, { record("bubble-minimum"); self.pet.applyScale(0.70) }),
            (6, { record("bubble-default"); self.pet.hideBubble() }),
            (12, { record("idle-after-loop") }),
            (13, { self.pet.playClick() }),
            (15, { record("click") }),
            (25, { record("return-to-idle"); self.pet.playDragFeedback() }),
            (27, { record("drag"); self.pet.playIdle() }),
            (29, { record("idle-restored") }),
            (30, {
                if let clip = self.library.random.clips.first(where: { $0.lastPathComponent == "蓝鲸现世.mov" }) {
                    self.pet.play(url: clip, loop: false, state: "wide-animation")
                }
            }),
            (32, { record("wide-animation") }),
            (34, {
                if let clip = self.library.random.clips.first(where: { $0.lastPathComponent == "放烟花.mov" }) {
                    self.pet.play(url: clip, loop: false, state: "full-canvas-effects")
                }
            }),
            (36, { record("full-canvas-effects") }),
            (38, {
                if let screen = self.pet.screen {
                    self.pet.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - 10, y: screen.visibleFrame.maxY - 10))
                    self.pet.keepFullyOnScreen()
                }
                record("screen-edge")
            }),
            (39, {
                self.pet.showBubble(text: "完整动画与提醒气泡显示检查", duration: 8)
            }),
            (41, { record("bubble") })
        ]
        let boundaryCases = ["left", "right", "top", "bottom",
                             "top-left", "top-right", "bottom-left", "bottom-right"]
        for (index, boundary) in boundaryCases.enumerated() {
            let phase = "release-\(boundary)"
            let delay = 42 + Double(index) * 0.75
            checks.append((delay, {
                self.pet.hideBubble()
                self.pet.applyScale([0.45, 0.70, 0.95, 1.15][index % 4])
                guard let screen = self.pet.screen ?? NSScreen.main else { return }
                let visible = screen.visibleFrame
                let size = self.pet.frame.size
                let center = NSPoint(x: visible.midX - size.width / 2,
                                     y: visible.midY - size.height / 2)
                self.pet.setFrameOrigin(center)
                let body = self.pet.visiblePetFrame.offsetBy(dx: -center.x, dy: -center.y)
                // 四边直接贴住角色轮廓，四角越界 16pt 后松手；透明留白不参与限制。
                let inset: CGFloat = boundary.contains("-") ? -16 : 0
                let x = boundary.contains("left") ? visible.minX - body.minX + inset :
                    (boundary.contains("right") ? visible.maxX - body.maxX - inset : center.x)
                let y = boundary.contains("bottom") ? visible.minY - body.minY + inset :
                    (boundary.contains("top") ? visible.maxY - body.maxY - inset : center.y)
                dragAndRelease(at: NSPoint(x: x, y: y))
                releasedOrigins[phase] = self.pet.frame.origin
            }))
            checks.append((delay + 0.5, { record(phase) }))
        }
        checks.append((49, {
            releasedOrigins["edge-bubble"] = self.pet.frame.origin
            releasedOrigins["after-edge-bubble"] = self.pet.frame.origin
            self.pet.showBubble(text: "靠边提醒结束后继续显示", duration: 2)
            record("edge-bubble")
        }))
        checks.append((52, { record("after-edge-bubble") }))
        checks.append((53, {
            if let visible = (self.pet.screen ?? NSScreen.main)?.visibleFrame {
                self.pet.prefs.lastPositionX = visible.maxX - 10
                self.pet.prefs.lastPositionY = visible.maxY - 10
                self.pet.restorePosition()
            }
            record("restore-offscreen-position")
            if let visible = (self.pet.screen ?? NSScreen.main)?.visibleFrame {
                let body = self.pet.visiblePetFrame.offsetBy(dx: -self.pet.frame.minX, dy: -self.pet.frame.minY)
                self.pet.setFrameOrigin(NSPoint(x: visible.minX - body.minX, y: visible.midY - body.midY))
                self.pet.rememberPosition()
                releasedOrigins["restore-edge-position"] = self.pet.frame.origin
                self.pet.placeAtDefaultPosition()
                self.pet.restorePosition()
            }
            record("restore-edge-position")
        }))
        checks.append((54, {
            self.pet.applyScale(0.70)
            if let visible = (self.pet.screen ?? NSScreen.main)?.visibleFrame {
                self.pet.setFrameOrigin(NSPoint(x: visible.midX - self.pet.frame.width / 2,
                                                y: visible.minY + 40))
            }
            releasedOrigins["after-reminder"] = self.pet.frame.origin
            self.pet.showReminder(text: longReminder, duration: 25)
        }))
        checks.append((54.2, { record("reminder-intro") }))
        checks.append((54.8, { record("reminder-centered") }))
        checks.append((55, {
            self.pet.showReminder(text: "主人，该站起来活动活动了，人家可不想你腰疼喵。（动作：双手扶桌，原地踮脚10次，慢慢站直后再轻轻伸个懒腰）", duration: 25)
        }))
        checks.append((55.8, { record("reminder-repeated") }))
        checks.append((67, { record("after-reminder") }))
        for (delay, action) in checks {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { action() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 68) {
            var expectedStates = ["idle": "idle", "idle-after-loop": "idle", "click": "click",
                                  "return-to-idle": "idle", "drag": "drag", "idle-restored": "idle",
                                  "wide-animation": "wide-animation", "full-canvas-effects": "full-canvas-effects"]
            for boundary in boundaryCases { expectedStates["release-\(boundary)"] = "idle" }
            expectedStates["edge-bubble"] = "idle"
            expectedStates["after-edge-bubble"] = "idle"
            expectedStates["restore-offscreen-position"] = "idle"
            expectedStates["restore-edge-position"] = "idle"
            expectedStates["after-reminder"] = "idle"
            for phase in ["reminder-intro", "reminder-centered", "reminder-repeated"] {
                expectedStates[phase] = "reminder"
            }
            let headBubblePhases = ["small", "large", "bubble-smallest", "bubble-minimum", "bubble-default",
                                    "reminder-intro", "reminder-centered", "reminder-repeated", "after-reminder"]
            let ok = singleReminderPerFire && blankMessagesUseFallback &&
                observations.count == 31 && observations.allSatisfy { observation in
                (expectedStates[observation["phase"] as? String ?? ""].map { expected in
                    expected == (observation["state"] as? String)
                } ?? true) &&
                ((observation["phase"] as? String != "idle-after-loop") || ((observation["loopCount"] as? Int ?? 0) >= 1)) &&
                (observation["serverGeometryValid"] as? Bool == true) &&
                (observation["petInsideServerWindow"] as? Bool == true) &&
                (observation["bubbleInsideServerWindow"] as? Bool == true) &&
                (observation["hasHitPixels"] as? Bool == true) &&
                (observation["canvasInsideWindow"] as? Bool == true) &&
                (observation["petFullyOnScreen"] as? Bool == true) &&
                (observation["bubbleFullyOnScreen"] as? Bool == true) &&
                (observation["bubbleInsideWindow"] as? Bool == true) &&
                (observation["bubbleTextFullyVisible"] as? Bool == true) &&
                ((observation["bubbleOverlapsAnimation"] as? Bool) == false) &&
                (!headBubblePhases.contains(observation["phase"] as? String ?? "") ||
                 (observation["bubbleGap"] as? CGFloat ?? 0) > 0) &&
                ((observation["phase"] as? String != "after-reminder") ||
                 (observation["reminderActive"] as? Bool == false)) &&
                (observation["windowVisible"] as? Bool == true) &&
                (observation["positionStable"] as? Bool == true) &&
                (observation["atRequestedBoundary"] as? Bool == true) &&
                ((observation["phase"] as? String != "after-edge-bubble") ||
                 (observation["bubbleVisible"] as? Bool == false)) &&
                ((observation["state"] as? String != "idle") ||
                 ((observation["transparentCornerPassesThrough"] as? Bool == true) &&
                  (observation["centerReceivesMouse"] as? Bool == true))) &&
                (observation["timeControlStatus"] as? Int == 2) &&
                ((observation["rate"] as? Float ?? 0) > 0) &&
                (observation["readyForDisplay"] as? Bool == true) &&
                (observation["itemStatus"] as? Int == 1) &&
                ((observation["videoWidth"] as? CGFloat) == 1280) &&
                ((observation["videoHeight"] as? CGFloat) == 720) &&
                ((observation["backingScale"] as? CGFloat) == (observation["layerScale"] as? CGFloat)) &&
                ((observation["error"] as? String) == "")
            }
            let report: [String: Any] = ["passed": ok, "observations": observations,
                                          "singleReminderPerFire": singleReminderPerFire,
                                          "blankMessagesUseFallback": blankMessagesUseFallback]
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("render-smoke.json"))
            }
            NSLog("[RenderTest] completed passed=%@", String(ok))
            NSApp.terminate(nil)
        }
    }

    /// 开发自检：验证气泡 → 设置窗口 → 提醒引擎（间隔压到 1 分钟）
    private func runSelfTest() {
        NSLog("[Pet] SELFTEST 开始")
        reminder.prefs.intervalMinutes = 1
        reminder.restartCycle()

        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.pet.playClick()
            self.pet.showBubble(text: "已经坐了好久啦，起来站一会儿嘛喵～", duration: 10, emphasize: true)
            NSLog("[Pet] SELFTEST 气泡已显示")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            let loc = NSPoint(x: self.pet.frame.width / 2, y: self.pet.frame.height / 2)
            let t = ProcessInfo.processInfo.systemUptime
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: loc,
                                             modifierFlags: [], timestamp: t,
                                             windowNumber: self.pet.windowNumber,
                                             context: nil, eventNumber: 0,
                                             clickCount: 1, pressure: 1),
               let up = NSEvent.mouseEvent(with: .leftMouseUp, location: loc,
                                           modifierFlags: [], timestamp: t + 0.1,
                                           windowNumber: self.pet.windowNumber,
                                           context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: 0) {
                self.pet.mouseDown(with: down)
                self.pet.mouseUp(with: up)
                NSLog("[Pet] SELFTEST 已注入点击 state=\(self.pet.state)")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.actionSettings()
            NSLog("[Pet] SELFTEST 设置窗口已打开")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 70) { [weak self] in
            guard let self else { return }
            NSLog("[Pet] SELFTEST 提醒计数=\(self.reminder.todayCount) 剩余=\(Int(self.reminder.remainingSeconds))s")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeSpaceAndWakeObservers()
        antigravity.stop()
        gemini.stop()
        deviceBattery.setEnabled(false)
        deviceBattery.setLowBatteryAlertEnabled(false)
        deviceBattery.setBrowsing(false)
        if let pet {
            prefs?.lastPositionX = pet.frame.minX
            prefs?.lastPositionY = pet.frame.minY
            prefs?.petScale = pet.prefs.petScale
            prefs?.alwaysOnTop = pet.prefs.alwaysOnTop
        }
        prefs?.save()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func screenChanged() {
        guard let pet else { return }
        guard !pet.isReminderActive else { return }
        syncPetDisplayAndBounds()
        if !hidePet, !reminder.isScreenLocked {
            pet.presentOnActiveSpace(forceReattach: !pet.isVisible || !pet.isOnActiveSpace)
            pet.ensurePlaybackAlive()
        }
    }

    private func syncPetDisplayAndBounds() {
        guard let pet, !pet.isReminderActive else { return }
        if let displayID = prefs.preferredDisplayID,
           PetWindow.screen(forDisplayID: displayID) != nil,
           pet.currentDisplayID != displayID {
            _ = pet.moveToDisplay(displayID)
            return
        }
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(pet.visiblePetFrame) }) {
            pet.keepFullyOnScreen()
        } else {
            pet.placeAtDefaultPosition(on: PetWindow.activeUserScreen())
        }
    }

    private func installSpaceAndWakeObservers() {
        guard workspaceObservers.isEmpty && distributedObservers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        let spaceObs = ws.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleActiveSpaceDidChange() }
        }
        let screensWakeObs = ws.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSessionWakeOrUnlock(reason: "screensDidWake") }
        }
        let sysWakeObs = ws.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSessionWakeOrUnlock(reason: "systemDidWake") }
        }
        let sessionActiveObs = ws.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSessionWakeOrUnlock(reason: "sessionDidBecomeActive") }
        }
        workspaceObservers = [spaceObs, screensWakeObs, sysWakeObs, sessionActiveObs]

        let dist = DistributedNotificationCenter.default()
        let unlockObs = dist.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSessionWakeOrUnlock(reason: "screenIsUnlocked") }
        }
        let saverStopObs = dist.addObserver(
            forName: Notification.Name("com.apple.screensaver.didstop"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleSessionWakeOrUnlock(reason: "screensaverDidStop") }
        }
        distributedObservers = [unlockObs, saverStopObs]
    }

    private func removeSpaceAndWakeObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { ws.removeObserver(obs) }
        workspaceObservers.removeAll()
        let dist = DistributedNotificationCenter.default()
        for obs in distributedObservers { dist.removeObserver(obs) }
        distributedObservers.removeAll()
    }

    private func handleActiveSpaceDidChange() {
        guard let pet, !hidePet, !reminder.isScreenLocked else { return }
        let needsReattach = !pet.isVisible || !pet.isOnActiveSpace
        if needsReattach {
            NSLog("[Pet] 空间切换后桌宠未在当前活跃桌面（visible=%@ onActiveSpace=%@），重新附着",
                  String(pet.isVisible), String(pet.isOnActiveSpace))
        }
        pet.presentOnActiveSpace(forceReattach: needsReattach)
        pet.ensurePlaybackAlive()
        scheduleSpaceFollowVerify(delays: [0.25], forceFirstReattach: false)
    }

    private func handleSessionWakeOrUnlock(reason: String) {
        guard !hidePet else { return }
        NSLog("[Pet] 检测到唤醒/解锁（%@），安排桌面空间与视频渲染恢复", reason)
        // 解锁/唤醒后 WindowServer 恢复 Space 需要短暂时间，分两阶段检查并在首次强制重附着。
        scheduleSpaceFollowVerify(delays: [0.35, 1.2], forceFirstReattach: true)
    }

    private func scheduleSpaceFollowVerify(delays: [TimeInterval], forceFirstReattach: Bool) {
        spaceSyncToken &+= 1
        let token = spaceSyncToken
        for (index, delay) in delays.enumerated() {
            let force = forceFirstReattach && index == 0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self,
                      self.spaceSyncToken == token,
                      let pet = self.pet,
                      !self.hidePet,
                      !self.reminder.isScreenLocked else { return }
                self.syncPetDisplayAndBounds()
                let reattach = force || !pet.isVisible || !pet.isOnActiveSpace
                pet.presentOnActiveSpace(forceReattach: reattach)
                pet.ensurePlaybackAlive()
            }
        }
    }

    // MARK: - 状态栏

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        statusMenu.delegate = self
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusPopover = StatusPopoverController(
            snapshotProvider: { [weak self] in
                guard let self else {
                    return StatusPopoverController.Snapshot(
                        reminderEnabled: false, isPaused: false, isInQuietHours: false,
                        remainingSeconds: 0, intervalMinutes: 45, pausedRemaining: nil,
                        todayCount: 0, hidePet: false, petScale: 0.7, alwaysOnTop: true,
                        showBatteryInMenuBar: false, selectedDeviceID: BatteryDevice.mouseID,
                        devices: [], isBatteryRefreshing: false,
                        antigravityCLIAvailable: false, antigravityKeepLoginEnabled: true,
                        antigravityTarget: .all, antigravityAccounts: [],
                        antigravityActiveAccount: nil, antigravitySyncedSummary: "",
                        antigravityHasLoggedOutTarget: false, antigravityIsBusy: false,
                        antigravityBusyMessage: nil, antigravityStatusMessage: nil,
                        antigravityErrorMessage: nil, antigravityAMGUIRunning: false,
                        antigravityAppInstalled: false, antigravityIDEInstalled: false,
                        geminiAppInstalled: false, geminiKeepLoginEnabled: true,
                        geminiProfiles: [], geminiActiveProfile: nil,
                        geminiNeedsRestore: false, geminiIsBusy: false,
                        geminiBusyMessage: nil, geminiErrorMessage: nil
                    )
                }
                let activeAG = self.antigravity.activeAccount
                let syncedSummary = activeAG.map { self.antigravity.syncedHostsSummary(for: $0.email) } ?? ""
                return StatusPopoverController.Snapshot(
                    reminderEnabled: self.prefs.reminderEnabled,
                    isPaused: self.reminder.isPaused,
                    isInQuietHours: self.reminder.isInQuietHours,
                    remainingSeconds: self.reminder.remainingSeconds,
                    intervalMinutes: self.prefs.intervalMinutes,
                    pausedRemaining: self.reminder.pausedRemaining,
                    todayCount: self.reminder.todayCount,
                    hidePet: self.hidePet,
                    petScale: self.prefs.petScale,
                    alwaysOnTop: self.prefs.alwaysOnTop,
                    showBatteryInMenuBar: self.prefs.showMouseBattery,
                    selectedDeviceID: self.deviceBattery.effectiveSelectedID,
                    devices: self.deviceBattery.devices,
                    isBatteryRefreshing: self.deviceBattery.isRefreshing,
                    antigravityCLIAvailable: self.antigravity.isCLIAvailable,
                    antigravityKeepLoginEnabled: self.antigravity.keepLoginEnabled,
                    antigravityTarget: self.antigravity.switchTarget,
                    antigravityAccounts: self.antigravity.accounts,
                    antigravityActiveAccount: activeAG,
                    antigravitySyncedSummary: syncedSummary,
                    antigravityHasLoggedOutTarget: self.antigravity.hasLoggedOutTarget,
                    antigravityIsBusy: self.antigravity.isBusy,
                    antigravityBusyMessage: self.antigravity.busyMessage,
                    antigravityStatusMessage: self.antigravity.lastStatusMessage,
                    antigravityErrorMessage: self.antigravity.lastErrorMessage,
                    antigravityAMGUIRunning: self.antigravity.isAMGUIRunning,
                    antigravityAppInstalled: self.antigravity.isAntigravityAppInstalled,
                    antigravityIDEInstalled: self.antigravity.isAntigravityIDEInstalled,
                    geminiAppInstalled: self.gemini.isGeminiAppInstalled,
                    geminiKeepLoginEnabled: self.gemini.keepLoginEnabled,
                    geminiProfiles: self.gemini.profiles,
                    geminiActiveProfile: self.gemini.activeProfile,
                    geminiNeedsRestore: self.gemini.needsCredentialRestore,
                    geminiIsBusy: self.gemini.isBusy,
                    geminiBusyMessage: self.gemini.busyMessage,
                    geminiErrorMessage: self.gemini.lastErrorMessage
                )
            },
            actions: StatusPopoverController.Actions(
                onPat: { [weak self] in self?.actionPat() },
                onToggleVisible: { [weak self] in self?.actionToggleVisible() },
                onFireNow: { [weak self] in self?.actionFireNow() },
                onRestart: { [weak self] in self?.actionRestart() },
                onPause: { [weak self] mins in self?.reminder.pause(minutes: mins) },
                onResume: { [weak self] in self?.actionResume() },
                onSelectScale: { [weak self] scale in
                    guard let self else { return }
                    self.prefs.petScale = scale
                    self.prefs.save()
                    self.pet.applyScale(scale)
                },
                onToggleAlwaysOnTop: { [weak self] in
                    guard let self else { return }
                    self.prefs.alwaysOnTop.toggle()
                    self.prefs.save()
                    self.pet.applyAlwaysOnTop(self.prefs.alwaysOnTop)
                },
                onToggleShowBattery: { [weak self] in self?.actionToggleMouseBattery() },
                onSelectDevice: { [weak self] device in self?.selectBatteryDevice(device) },
                onRefreshBattery: { [weak self] in self?.actionRefreshMouseBattery() },
                onManageBattery: { [weak self] in self?.actionManageBattery() },
                onLaunchAntigravity: { [weak self] target in
                    self?.antigravity.launchAntigravity(target: target)
                },
                onSwitchAntigravityAccount: { [weak self] account in
                    self?.antigravity.switchAccount(account)
                },
                onRestoreAntigravityLogin: { [weak self] in
                    self?.antigravity.restoreCurrentLogin()
                },
                onRefreshAntigravity: { [weak self] in
                    self?.antigravity.refresh(silent: false, restoreIfEmpty: true, ensureKeepLogin: false)
                },
                onLoginAntigravityAccount: { [weak self] in
                    self?.antigravity.loginNewAccount()
                },
                onManageAntigravity: { [weak self] in
                    self?.actionOpenAntigravitySettings()
                },
                onLaunchGemini: { [weak self] in
                    self?.gemini.launchGemini()
                },
                onSwitchGeminiProfile: { [weak self] alias in
                    self?.gemini.switchProfile(alias: alias, launchAfter: true)
                },
                onRestoreGeminiSnapshot: { [weak self] in
                    self?.gemini.restoreActiveSnapshotNow(launchAfter: false)
                },
                onRefreshGemini: { [weak self] in
                    self?.gemini.refresh(ensureKeepLogin: false)
                },
                onCreateGeminiSlot: { [weak self] in
                    self?.gemini.createNewSlotAndLaunch()
                },
                onManageGemini: { [weak self] in
                    self?.actionOpenGeminiSettings()
                },
                onOpenSettings: { [weak self] in self?.actionSettings() },
                onQuit: { [weak self] in self?.actionQuit() }
            )
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if let w = self?.statusItem.button?.window {
                NSLog("[Pet] 状态栏窗口 frame=\(w.frame) visible=\(w.isVisible)")
            } else {
                NSLog("[Pet] 状态栏窗口不存在")
            }
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp ||
            (event?.modifierFlags.contains(.control) == true)
        if isRightClick {
            statusPopover?.close()
            statusItem.menu = statusMenu
            sender.performClick(nil)
            statusItem.menu = nil
        } else {
            statusPopover?.toggle(relativeTo: sender)
        }
    }

    private func selectBatteryDevice(_ device: BatteryDevice) {
        prefs.batteryDeviceID = device.id
        prefs.batteryDeviceName = device.name
        prefs.showMouseBattery = true
        prefs.save()
        pet.prefs = prefs
        settings.updateBatterySelection(prefs)
        deviceBattery.configure(enabled: true, selectedID: device.id, selectedName: device.name,
                                lowBatteryAlertEnabled: prefs.lowBatteryAlertEnabled)
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let statusItem, let button = statusItem.button, let prefs else { return }
        let lowDevices = prefs.lowBatteryAlertEnabled ? deviceBattery.lowBatteryDevices : []
        let hasLowBattery = !lowDevices.isEmpty
        statusItem.length = prefs.showMouseBattery ? 34 : NSStatusItem.squareLength
        button.image = PetStatusIcon.image(showBattery: prefs.showMouseBattery,
                                          reading: deviceBattery.reading,
                                          stale: deviceBattery.isStale,
                                          lowBattery: hasLowBattery)
        button.imagePosition = .imageOnly
        if prefs.showMouseBattery {
            button.toolTip = deviceBattery.toolTip
        } else {
            if !lowDevices.isEmpty {
                let summary = lowDevices.compactMap { d in d.reading.map { "\(d.name) \($0.percent)%" } }.joined(separator: "、")
                button.toolTip = "LuckyPet · 久坐提醒\n低电量设备：\(summary)"
            } else {
                button.toolTip = "LuckyPet · 久坐提醒"
            }
        }
        button.setAccessibilityLabel(prefs.showMouseBattery ? deviceBattery.statusText : "LuckyPet · 桌宠")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let reminder else { return }

        // 精简状态摘要行（合并标题、倒计时与今日次数）
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.5.3"
        let statusText: String
        if !prefs.reminderEnabled {
            statusText = "提醒已关闭"
        } else if reminder.isPaused {
            let m = Int((reminder.pausedRemaining ?? 0) / 60) + 1
            statusText = "已暂停 · 约 \(m) 分钟后恢复"
        } else if reminder.isInQuietHours {
            statusText = "免打扰时段中"
        } else {
            let s = Int(reminder.remainingSeconds)
            statusText = String(format: "下次提醒 %d:%02d 后", s / 60, s % 60)
        }
        let header = NSMenuItem(title: "LuckyPet v\(version) · \(statusText) · 今日 \(reminder.todayCount) 次",
                                action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        if hidePet {
            menu.addItem(item("显示桌宠", #selector(actionToggleVisible), "h"))
            menu.addItem(.separator())
        }

        // 设备与电量（保留核心快捷开关，详情状态合并一行）
        let batteryToggle = item("显示设备电量", #selector(actionToggleMouseBattery), "")
        batteryToggle.state = prefs.showMouseBattery ? .on : .off
        menu.addItem(batteryToggle)
        let lowBatteryToggle = item("低电量通知（≤30%）", #selector(actionToggleLowBatteryAlert), "")
        lowBatteryToggle.state = prefs.lowBatteryAlertEnabled ? .on : .off
        menu.addItem(lowBatteryToggle)
        if prefs.showMouseBattery {
            let batterySummary = NSMenuItem(title: deviceBattery.statusText, action: nil, keyEquivalent: "")
            batterySummary.isEnabled = false
            menu.addItem(batterySummary)
            let refresh = item("立即刷新设备电量", #selector(actionRefreshMouseBattery), "")
            refresh.isEnabled = !deviceBattery.isRefreshing
            menu.addItem(refresh)
        }
        menu.addItem(item("设备与电量…", #selector(actionManageBattery), ""))
        menu.addItem(antigravityAccountMenuItem())
        menu.addItem(geminiAccountMenuItem())
        menu.addItem(.separator())

        // 折叠组：提醒与互动
        let reminderGroup = NSMenuItem(title: "提醒与互动", action: nil, keyEquivalent: "")
        let reminderSub = NSMenu()
        reminderSub.addItem(item("摸摸头", #selector(actionPat), "t"))
        reminderSub.addItem(item("立即提醒", #selector(actionFireNow), "r"))
        reminderSub.addItem(item("本轮重新计时", #selector(actionRestart), ""))
        reminderSub.addItem(.separator())
        for (label, mins) in [("暂停 15 分钟", 15), ("暂停 30 分钟", 30), ("暂停 1 小时", 60), ("暂停 2 小时", 120)] {
            let i = NSMenuItem(title: label, action: #selector(actionPause(_:)), keyEquivalent: "")
            i.target = self
            i.tag = mins
            reminderSub.addItem(i)
        }
        let resume = NSMenuItem(title: "恢复提醒", action: #selector(actionResume), keyEquivalent: "")
        resume.target = self
        resume.isEnabled = reminder.isPaused
        reminderSub.addItem(resume)
        reminderGroup.submenu = reminderSub
        menu.addItem(reminderGroup)

        // 折叠组：桌宠控制
        let petGroup = NSMenuItem(title: "桌宠控制", action: nil, keyEquivalent: "")
        let petSub = NSMenu()
        petSub.addItem(item(hidePet ? "显示桌宠" : "隐藏桌宠", #selector(actionToggleVisible), "h"))
        let sizeItem = NSMenuItem(title: "桌宠大小", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for (label, v) in [("小 (45%)", 0.45), ("中 (55%)", 0.55), ("大 (75%)", 0.75), ("特大 (95%)", 0.95)] {
            let i = NSMenuItem(title: label, action: #selector(actionScale(_:)), keyEquivalent: "")
            i.target = self
            i.tag = Int(v * 100)
            i.state = abs(prefs.petScale - v) < 0.02 ? .on : .off
            sizeMenu.addItem(i)
        }
        sizeItem.submenu = sizeMenu
        petSub.addItem(sizeItem)
        let top = NSMenuItem(title: "始终置顶", action: #selector(actionToggleTop), keyEquivalent: "")
        top.target = self
        top.state = prefs.alwaysOnTop ? .on : .off
        petSub.addItem(top)
        petSub.addItem(displayAssignmentMenuItem())
        petGroup.submenu = petSub
        menu.addItem(petGroup)

        menu.addItem(.separator())
        menu.addItem(item("提醒设置…", #selector(actionSettings), ","))
        menu.addItem(item("打开配置目录", #selector(actionOpenConfigDir), ""))
        menu.addItem(.separator())
        menu.addItem(item("退出", #selector(actionQuit), "q"))
    }

    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func displayAssignmentMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "分配到显示器", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let follow = NSMenuItem(title: "跟随桌宠当前屏幕",
                                action: #selector(actionFollowCurrentDisplay),
                                keyEquivalent: "")
        follow.target = self
        follow.state = prefs.preferredDisplayID == nil ? .on : .off
        submenu.addItem(follow)

        let screens = NSScreen.screens.sorted { lhs, rhs in
            (PetWindow.displayID(for: lhs) ?? 0) < (PetWindow.displayID(for: rhs) ?? 0)
        }
        if !screens.isEmpty { submenu.addItem(.separator()) }
        let mainDisplayID = PetWindow.displayID(for: NSScreen.main)
        for screen in screens {
            guard let displayID = PetWindow.displayID(for: screen) else { continue }
            let title = displayID == mainDisplayID
                ? "主显示器 · \(screen.localizedName)"
                : screen.localizedName
            let entry = NSMenuItem(title: title,
                                   action: #selector(actionAssignDisplay(_:)),
                                   keyEquivalent: "")
            entry.target = self
            entry.representedObject = NSNumber(value: displayID)
            entry.state = prefs.preferredDisplayID == displayID ? .on : .off
            submenu.addItem(entry)
        }
        item.submenu = submenu
        return item
    }

    private func popUpPetMenu(at screenPoint: NSPoint) {
        let menu = NSMenu()
        menu.addItem(item("摸摸头", #selector(actionPat), ""))
        menu.addItem(item("立即提醒", #selector(actionFireNow), ""))
        menu.addItem(item("暂停 30 分钟", #selector(actionPause30), ""))
        menu.addItem(.separator())
        menu.addItem(antigravityAccountMenuItem())
        menu.addItem(geminiAccountMenuItem())
        menu.addItem(item("提醒设置…", #selector(actionSettings), ""))
        menu.addItem(displayAssignmentMenuItem())
        menu.addItem(item(hidePet ? "显示桌宠" : "隐藏桌宠", #selector(actionToggleVisible), ""))
        menu.addItem(.separator())
        menu.addItem(item("退出", #selector(actionQuit), ""))
        menu.popUp(positioning: nil, at: screenPoint, in: nil)
    }

    // MARK: - 菜单动作

    @objc private func actionToggleMouseBattery() {
        prefs.showMouseBattery.toggle()
        prefs.save()
        pet.prefs.showMouseBattery = prefs.showMouseBattery
        settings.updateMouseBatteryVisibility(prefs.showMouseBattery)
        deviceBattery.setEnabled(prefs.showMouseBattery)
        updateStatusIcon()
    }

    @objc private func actionToggleLowBatteryAlert() {
        prefs.lowBatteryAlertEnabled.toggle()
        prefs.save()
        pet.prefs.lowBatteryAlertEnabled = prefs.lowBatteryAlertEnabled
        settings.updateLowBatteryAlert(prefs.lowBatteryAlertEnabled)
        deviceBattery.setLowBatteryAlertEnabled(prefs.lowBatteryAlertEnabled)
        updateStatusIcon()
        batteryDevicesWindow?.update()
    }

    @objc private func actionRefreshMouseBattery() {
        deviceBattery.refresh()
    }

    @objc private func actionManageBattery() {
        if batteryDevicesWindow == nil {
            batteryDevicesWindow = BatteryDevicesWindowController(monitor: deviceBattery,
                selectDevice: { [weak self] device in
                    self?.selectBatteryDevice(device)
                },
                toggleEnabled: { [weak self] in self?.actionToggleMouseBattery() },
                toggleLowBatteryAlert: { [weak self] in self?.actionToggleLowBatteryAlert() })
        }
        batteryDevicesWindow?.show()
    }

    @objc private func actionPat() {
        guard !hidePet, !pet.isReminderActive else { return }
        pet.playClick()
        let text = prefs.clickMessages.randomElement() ?? "喵～"
        pet.showBubble(text: text, duration: 8)
    }

    @objc private func actionFireNow() {
        reminder.fireNow()
    }

    @objc private func actionRestart() {
        reminder.restartCycle()
    }

    @objc private func actionPause(_ sender: NSMenuItem) {
        reminder.pause(minutes: sender.tag)
    }

    @objc private func actionPause30() {
        reminder.pause(minutes: 30)
    }

    @objc private func actionResume() {
        reminder.resume()
    }

    @objc private func actionToggleVisible() {
        hidePet.toggle()
        if hidePet {
            spaceSyncToken &+= 1
            pet.hideFromDesktop()
        } else {
            let targetScreen: NSScreen?
            if let displayID = prefs.preferredDisplayID,
               let pinned = PetWindow.screen(forDisplayID: displayID) {
                targetScreen = pinned
            } else {
                targetScreen = PetWindow.activeUserScreen()
            }
            pet.showOnActiveSpace(preferredScreen: targetScreen, forceReloadPlayback: true)
            scheduleSpaceFollowVerify(delays: [0.25], forceFirstReattach: false)
        }
        settings.updatePetVisibility(hidden: hidePet)
        if statusPopover?.isShown == true { statusPopover?.refresh() }
    }

    @objc private func actionScale(_ sender: NSMenuItem) {
        let v = Double(sender.tag) / 100.0
        prefs.petScale = v
        prefs.save()
        pet.applyScale(v)
        if statusPopover?.isShown == true { statusPopover?.refresh() }
    }

    @objc private func actionToggleTop() {
        prefs.alwaysOnTop.toggle()
        prefs.save()
        pet.applyAlwaysOnTop(prefs.alwaysOnTop)
        if statusPopover?.isShown == true { statusPopover?.refresh() }
    }

    @objc private func actionAssignDisplay(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else { return }
        let displayID = number.uint32Value
        guard pet.moveToDisplay(displayID) else { return }
        prefs.preferredDisplayID = displayID
        prefs.save()
    }

    @objc private func actionFollowCurrentDisplay() {
        prefs.preferredDisplayID = nil
        prefs.save()
    }

    @objc private func actionSettings() {
        openSettings(initialSection: nil)
    }

    @objc private func actionOpenAntigravitySettings() {
        openSettings(initialSection: .antigravity)
    }

    @objc private func actionOpenGeminiSettings() {
        openSettings(initialSection: .gemini)
    }

    private func openSettings(initialSection: SettingsWindowController.Section?) {
        settings.updatePetVisibility(hidden: hidePet)
        settings.show(prefs: prefs,
                      initialSection: initialSection,
                      onChange: { [weak self] newPrefs in
                          guard let self else { return }
                          let oldTop = self.prefs.alwaysOnTop
                          let oldScale = self.prefs.petScale
                          let oldLaunch = self.prefs.launchAtLogin
                          let oldDisplay = self.prefs.preferredDisplayID
                          self.prefs = newPrefs
                          self.pet.prefs = newPrefs
                          newPrefs.save()
                          self.reminder.prefs = newPrefs
                          self.deviceBattery.configure(enabled: newPrefs.showMouseBattery, selectedID: newPrefs.batteryDeviceID,
                                                       selectedName: newPrefs.batteryDeviceName,
                                                       lowBatteryAlertEnabled: newPrefs.lowBatteryAlertEnabled)
                          self.antigravity.configure(from: newPrefs, triggerRefresh: false)
                          self.gemini.configure(from: newPrefs, triggerRefresh: false)
                          self.updateStatusIcon()
                          self.batteryDevicesWindow?.update()
                          if self.statusPopover?.isShown == true { self.statusPopover?.refresh() }
                          if abs(oldScale - newPrefs.petScale) > 0.001 {
                              if !self.pet.isReminderActive { self.pet.applyGeometry() }
                          }
                          if oldTop != newPrefs.alwaysOnTop {
                              self.pet.applyAlwaysOnTop(newPrefs.alwaysOnTop)
                          }
                          if oldLaunch != newPrefs.launchAtLogin {
                              self.setLaunchAtLogin(newPrefs.launchAtLogin)
                          }
                          if oldDisplay != newPrefs.preferredDisplayID,
                             let displayID = newPrefs.preferredDisplayID {
                              _ = self.pet.moveToDisplay(displayID)
                          }
                      },
                      onFireNow: { [weak self] in
                          self?.reminder.fireNow()
                      },
                      onQuit: {
                          NSApp.terminate(nil)
                      })
    }

    // MARK: - Antigravity 凭证保留与快捷切号

    private func wireAntigravity() {
        antigravity.onChange = { [weak self] in
            guard let self else { return }
            self.settings.updateAntigravitySection()
            if self.statusPopover?.isShown == true {
                self.statusPopover?.refresh()
            }
        }
        antigravity.onPreferredAccountAdopted = { [weak self] id, email in
            guard let self else { return }
            guard self.prefs.antigravityPreferredAccountID != id ||
                    self.prefs.antigravityPreferredAccountEmail != email else { return }
            self.prefs.antigravityPreferredAccountID = id
            self.prefs.antigravityPreferredAccountEmail = email
            self.prefs.save()
        }
        antigravity.onActionFeedback = { [weak self] message, ok in
            guard let self else { return }
            guard self.prefs.antigravityShowBubbleOnSwitch,
                  !self.hidePet,
                  !self.reminder.isScreenLocked,
                  !self.pet.isReminderActive else { return }
            let bubble = ok ? "\(message) 喵～" : "唔，\(message) 喵"
            self.pet.showBubble(text: bubble, duration: 6)
        }

        settings.bindAntigravityManager(antigravity)
        settings.onEnterAntigravitySection = { [weak self] in
            self?.antigravity.refresh(silent: true, restoreIfEmpty: true, ensureKeepLogin: false)
        }
        settings.onAntigravityRefresh = { [weak self] in
            self?.antigravity.refresh(silent: false, restoreIfEmpty: true, ensureKeepLogin: false)
        }
        settings.onAntigravitySwitch = { [weak self] account in
            self?.antigravity.switchAccount(account)
        }
        settings.onAntigravityLaunch = { [weak self] target in
            self?.antigravity.launchAntigravity(target: target)
        }
        settings.onAntigravityRestore = { [weak self] in
            self?.antigravity.restoreCurrentLogin()
        }
        settings.onAntigravityLogin = { [weak self] in
            self?.antigravity.loginNewAccount()
        }
        settings.onAntigravityBackup = { [weak self] in
            self?.antigravity.backupCredentialsNow()
        }
        settings.onAntigravityRestoreBackup = { [weak self] in
            self?.antigravity.restoreCredentialsFromBackup()
        }
        settings.onAntigravityStopAMBackground = { [weak self] in
            self?.antigravity.disableAMBackgroundNow(stopRunningGUI: true)
        }

        let isIsolatedTest = ProcessInfo.processInfo.environment["LUCKY_PET_CONFIG_DIR"] != nil
            || ProcessInfo.processInfo.environment["LUCKY_PET_SKIP_AM"] == "1"
        antigravity.configure(from: prefs, triggerRefresh: false)
        if !isIsolatedTest {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                self.antigravity.refresh(
                    silent: true,
                    restoreIfEmpty: true,
                    ensureKeepLogin: self.prefs.antigravityKeepLoginEnabled
                )
            }
        }
    }

    private func antigravityAccountMenuItem() -> NSMenuItem {
        let activeLabel = antigravity.activeAccount?.displayName
        let title = activeLabel.map { "Antigravity 账号（\($0)）" } ?? "Antigravity 账号"
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()

        if antigravity.isAntigravityAppInstalled {
            let launchApp = item("启动 Antigravity", #selector(actionLaunchAntigravityApp), "")
            launchApp.isEnabled = !antigravity.isBusy
            sub.addItem(launchApp)
        }
        if antigravity.isAntigravityIDEInstalled {
            let launchIDE = item("启动 Antigravity IDE", #selector(actionLaunchAntigravityIDE), "")
            launchIDE.isEnabled = !antigravity.isBusy
            sub.addItem(launchIDE)
        }
        if antigravity.isAntigravityAppInstalled || antigravity.isAntigravityIDEInstalled {
            sub.addItem(.separator())
        }

        if !antigravity.isCLIAvailable {
            let missing = NSMenuItem(title: "未检测到 am CLI", action: nil, keyEquivalent: "")
            missing.isEnabled = false
            sub.addItem(missing)
        } else if antigravity.accounts.isEmpty {
            let empty = NSMenuItem(title: "暂无已保存账号", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            let activeID = antigravity.activeAccount?.id
            for account in antigravity.accounts {
                let entryTitle = account.displayName == account.email
                    ? account.email
                    : "\(account.displayName)（\(account.email)）"
                let entry = NSMenuItem(title: entryTitle,
                                       action: #selector(actionSwitchAntigravityAccount(_:)),
                                       keyEquivalent: "")
                entry.target = self
                entry.representedObject = account.id
                entry.state = (account.id == activeID) ? .on : .off
                entry.isEnabled = !antigravity.isBusy && !account.isUnavailable
                sub.addItem(entry)
            }
        }

        sub.addItem(.separator())
        let restore = item("立即恢复当前登录凭证", #selector(actionRestoreAntigravityLogin), "")
        restore.isEnabled = antigravity.isCLIAvailable && !antigravity.isBusy
        sub.addItem(restore)

        let login = item("添加新账号（浏览器登录）…", #selector(actionLoginAntigravityAccount), "")
        login.isEnabled = antigravity.isCLIAvailable && !antigravity.isBusy
        sub.addItem(login)

        let refresh = item("刷新账号状态", #selector(actionRefreshAntigravity), "")
        refresh.isEnabled = antigravity.isCLIAvailable && !antigravity.isBusy
        sub.addItem(refresh)

        sub.addItem(.separator())
        sub.addItem(item("账号与凭证设置…", #selector(actionOpenAntigravitySettings), ""))
        root.submenu = sub
        return root
    }

    @objc private func actionLaunchAntigravityApp() {
        antigravity.launchAntigravity(target: .app)
    }

    @objc private func actionLaunchAntigravityIDE() {
        antigravity.launchAntigravity(target: .ide)
    }

    @objc private func actionSwitchAntigravityAccount(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let account = antigravity.accounts.first(where: { $0.id == id }) else { return }
        antigravity.switchAccount(account)
    }

    @objc private func actionRestoreAntigravityLogin() {
        antigravity.restoreCurrentLogin()
    }

    @objc private func actionLoginAntigravityAccount() {
        antigravity.loginNewAccount()
    }

    @objc private func actionRefreshAntigravity() {
        antigravity.refresh(silent: false, restoreIfEmpty: true, ensureKeepLogin: false)
    }

    // MARK: - Gemini 桌面版槽位切换与防掉登

    private func wireGemini() {
        gemini.onChange = { [weak self] in
            guard let self else { return }
            self.settings.updateGeminiSection()
            if self.statusPopover?.isShown == true {
                self.statusPopover?.refresh()
            }
        }
        gemini.onPreferredAliasAdopted = { [weak self] alias in
            guard let self else { return }
            guard self.prefs.geminiPreferredAlias != alias else { return }
            self.prefs.geminiPreferredAlias = alias
            self.prefs.save()
        }
        gemini.onActionFeedback = { [weak self] message, ok in
            guard let self else { return }
            guard self.prefs.geminiShowBubbleOnSwitch,
                  !self.hidePet,
                  !self.reminder.isScreenLocked,
                  !self.pet.isReminderActive else { return }
            let bubble = ok ? "\(message) 喵～" : "唔，\(message) 喵"
            self.pet.showBubble(text: bubble, duration: 6)
        }

        settings.bindGeminiManager(gemini)
        settings.onEnterGeminiSection = { [weak self] in
            self?.gemini.refresh(ensureKeepLogin: false)
        }
        settings.onGeminiRefresh = { [weak self] in
            self?.gemini.refresh(ensureKeepLogin: false)
        }
        settings.onGeminiSwitch = { [weak self] alias in
            self?.gemini.switchProfile(alias: alias, launchAfter: true)
        }
        settings.onGeminiLaunch = { [weak self] in
            self?.gemini.launchGemini()
        }
        settings.onGeminiCreateSlot = { [weak self] in
            self?.gemini.createNewSlotAndLaunch()
        }
        settings.onGeminiBackupAll = { [weak self] in
            self?.gemini.backupAllSnapshotsNow()
        }
        settings.onGeminiRestoreActive = { [weak self] in
            self?.gemini.restoreActiveSnapshotNow(launchAfter: false)
        }

        let isIsolatedTest = ProcessInfo.processInfo.environment["LUCKY_PET_CONFIG_DIR"] != nil
            || ProcessInfo.processInfo.environment["LUCKY_PET_SKIP_AM"] == "1"
        gemini.configure(from: prefs, triggerRefresh: false)
        if !isIsolatedTest {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self else { return }
                self.gemini.refresh(ensureKeepLogin: self.prefs.geminiKeepLoginEnabled)
            }
        }
    }

    private func geminiAccountMenuItem() -> NSMenuItem {
        let activeLabel = gemini.activeProfile?.displayName
        let title = activeLabel.map { "Gemini 桌面版（\($0)）" } ?? "Gemini 桌面版"
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()

        if gemini.isGeminiAppInstalled {
            let launch = item("启动 Gemini", #selector(actionLaunchGemini), "")
            launch.isEnabled = !gemini.isBusy
            sub.addItem(launch)
            sub.addItem(.separator())
        }

        if gemini.profiles.isEmpty {
            let empty = NSMenuItem(title: "暂未发现已登录槽位", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            let activeAlias = gemini.activeProfile?.alias
            for profile in gemini.profiles {
                let entryTitle = profile.displayName == profile.alias
                    ? profile.alias
                    : "\(profile.displayName)（\(profile.alias)）"
                let entry = NSMenuItem(title: entryTitle,
                                       action: #selector(actionSwitchGeminiProfile(_:)),
                                       keyEquivalent: "")
                entry.target = self
                entry.representedObject = profile.alias
                entry.state = (profile.alias == activeAlias) ? .on : .off
                entry.isEnabled = !gemini.isBusy
                sub.addItem(entry)
            }
        }

        sub.addItem(.separator())
        let restore = item("恢复当前槽位凭证快照", #selector(actionRestoreGeminiSnapshot), "")
        restore.isEnabled = !gemini.isBusy && (gemini.activeProfile?.hasSnapshotBackup == true)
        sub.addItem(restore)

        let newSlot = item("新增槽位登录…", #selector(actionCreateGeminiSlot), "")
        newSlot.isEnabled = !gemini.isBusy && gemini.isGeminiAppInstalled
        sub.addItem(newSlot)

        let refresh = item("刷新 Gemini 槽位", #selector(actionRefreshGemini), "")
        refresh.isEnabled = !gemini.isBusy
        sub.addItem(refresh)

        sub.addItem(.separator())
        sub.addItem(item("Gemini 账号设置…", #selector(actionOpenGeminiSettings), ""))
        root.submenu = sub
        return root
    }

    @objc private func actionLaunchGemini() {
        gemini.launchGemini()
    }

    @objc private func actionSwitchGeminiProfile(_ sender: NSMenuItem) {
        guard let alias = sender.representedObject as? String else { return }
        gemini.switchProfile(alias: alias, launchAfter: true)
    }

    @objc private func actionRestoreGeminiSnapshot() {
        gemini.restoreActiveSnapshotNow(launchAfter: false)
    }

    @objc private func actionCreateGeminiSlot() {
        gemini.createNewSlotAndLaunch()
    }

    @objc private func actionRefreshGemini() {
        gemini.refresh(ensureKeepLogin: false)
    }

    @objc private func actionOpenConfigDir() {
        NSWorkspace.shared.open(Preferences.storePath.deletingLastPathComponent())
    }

    @objc private func actionQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - 提醒投递

    private func deliverReminder(_ text: String) {
        // 锁屏/息屏期间绝不弹出气泡、不发系统通知、不播提示音
        guard !reminder.isScreenLocked else { return }
        if !hidePet {
            pet.presentOnActiveSpace(forceReattach: !pet.isVisible || !pet.isOnActiveSpace)
            pet.ensurePlaybackAlive()
            pet.showReminder(text: text, duration: TimeInterval(prefs.breakSeconds))
        }

        if prefs.playSound {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
        if prefs.showSystemNotification {
            sendNotification(title: "该起来活动啦", body: text)
        }
    }

    private func deliverLowBatteryAlerts(_ alerts: [LowBatteryAlert]) {
        guard !alerts.isEmpty else { return }
        updateStatusIcon()
        // 锁屏/息屏期间不弹窗、不发提示音，保持静默
        guard !reminder.isScreenLocked else { return }
        for alert in alerts {
            NSLog("[Pet] 低电量通知: %@ %d%%", alert.deviceName, alert.percent)
            sendNotification(title: alert.notificationTitle,
                             body: alert.notificationBody,
                             identifier: "low-battery-\(alert.deviceID)")
        }
        if prefs.playSound {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
        if !hidePet {
            pet.presentOnActiveSpace(forceReattach: !pet.isVisible || !pet.isOnActiveSpace)
            pet.ensurePlaybackAlive()
            let bubbleText: String
            if alerts.count == 1, let first = alerts.first {
                bubbleText = "主人，\(first.deviceName) 电量只剩 \(first.percent)% 啦，记得充电喵～"
            } else {
                let summary = alerts.map { "\($0.deviceName)（\($0.percent)%）" }.joined(separator: "、")
                bubbleText = "主人，\(summary) 电量不足 30% 啦，记得充电喵～"
            }
            pet.showReminder(text: bubbleText, duration: TimeInterval(prefs.breakSeconds))
        }
    }

    private func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, err in
            if let err { NSLog("[Pet] 通知授权失败: \(err.localizedDescription)") }
            NSLog("[Pet] 通知授权 granted=\(granted)")
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    private func sendNotification(title: String, body: String, identifier: String = UUID().uuidString) {
        if Bundle.main.bundleIdentifier != nil {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = prefs.playSound ? .default : nil
            let req = UNNotificationRequest(identifier: identifier,
                                            content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req) { err in
                if let err { NSLog("[Pet] 通知投递失败: \(err.localizedDescription)") }
            }
        } else {
            // 无 bundle 环境（开发调试）退化到 osascript
            let escTitle = title.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let escBody = body.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "display notification \"\(escBody)\" with title \"\(escTitle)\""]
            try? p.run()
        }
    }

    // MARK: - 随机动作

    private func scheduleIdleActions() {
        idleTimer?.invalidate()
        let interval = Double.random(in: 22...45)
        idleTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.pet.state == "idle", !self.pet.isBubbleVisible, !self.pet.isReminderActive,
                   !self.hidePet, !self.reminder.isScreenLocked, self.prefs.randomActionsEnabled {
                    self.pet.playRandom()
                }
                self.scheduleIdleActions()
            }
        }
    }

    // MARK: - 开机自启

    private func setLaunchAtLogin(_ on: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if on {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("[Pet] 开机自启设置失败: \(error.localizedDescription)")
                let alert = NSAlert()
                alert.messageText = "开机自启设置失败"
                alert.informativeText = "请把 App 拖到「应用程序」文件夹后再试。\n\(error.localizedDescription)"
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }
}
