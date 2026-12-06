import Cocoa
import Foundation

/// 久坐提醒引擎：固定间隔循环，支持静音时段、临时暂停、锁屏自动静默与立即触发。
@MainActor
final class ReminderEngine {

    /// 锁屏离开达到该时长后解锁自动重新计时（默认 5 分钟，视为已起身活动）。
    static let unlockResetThreshold: TimeInterval = 5 * 60

    var prefs: Preferences {
        didSet { resetIfIntervalChanged(oldValue) }
    }

    /// 触发提醒（参数为文案）
    var onFire: ((String) -> Void)?

    private var timer: Timer?
    private var elapsed: TimeInterval = 0
    private var pausedUntil: Date?
    private var todayKey: String = ""
    private(set) var todayCount: Int = 0

    // 锁屏 / 息屏 / 睡眠状态追踪（通知监听 + CGSession 实时兜底）
    private var lockNotified = false
    private var screenAsleep = false
    private var sessionInactive = false
    private var lockedAt: Date?
    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private let systemLockQuery: () -> Bool

    init(prefs: Preferences, systemLockQuery: @escaping () -> Bool = ReminderEngine.queryCGSessionLocked) {
        self.prefs = prefs
        self.systemLockQuery = systemLockQuery
        self.todayKey = Self.dayKey(Date())
        self.lockNotified = systemLockQuery()
        if self.lockNotified {
            self.lockedAt = Date()
        }
    }

    deinit {
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    var intervalSeconds: TimeInterval { TimeInterval(max(1, prefs.intervalMinutes)) * 60 }

    var remainingSeconds: TimeInterval {
        max(0, intervalSeconds - elapsed)
    }

    var isPaused: Bool {
        if let until = pausedUntil, until > Date() { return true }
        return false
    }

    var isInQuietHours: Bool {
        let now = Date()
        if prefs.quietHoursEnabled,
           Preferences.nowInRange(now, start: prefs.quietStart, end: prefs.quietEnd) {
            return true
        }
        if prefs.nightSilenceEnabled,
           Preferences.nowInRange(now, start: prefs.nightStart, end: prefs.nightEnd) {
            return true
        }
        return false
    }

    /// 当前是否处于锁屏、息屏、睡眠或切换用户状态。
    var isScreenLocked: Bool {
        lockNotified || screenAsleep || sessionInactive || systemLockQuery()
    }

    /// 当前是否在有效计时（未暂停、不在静音时段、未锁屏、已启用）
    var isActive: Bool {
        prefs.reminderEnabled && !isPaused && !isInQuietHours && !isScreenLocked
    }

    func start() {
        installLockObservers()
        refreshLockState()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        removeLockObservers()
    }

    /// 推进一秒计时（供定时器和单元测试调用）。
    func tick(now: Date = Date()) {
        rolloverDayIfNeeded(now: now)
        refreshLockState(now: now)
        guard prefs.reminderEnabled else { return }
        guard !isPaused, !isInQuietHours, !isScreenLocked else { return }
        elapsed += 1
        if elapsed >= intervalSeconds {
            elapsed = 0
            todayCount += 1
            onFire?(pickMessage())
        }
    }

    /// 立即提醒一次（不影响计时进度）
    func fireNow() {
        rolloverDayIfNeeded()
        todayCount += 1
        onFire?(pickMessage())
    }

    /// 每行是一条候选提醒；兼容旧配置中多条文案被存进同一个数组项的情况。
    private func pickMessage() -> String {
        let messages = prefs.reminderMessages
            .flatMap { $0.components(separatedBy: .newlines) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return messages.randomElement() ?? "该起来活动一下啦喵～"
    }

    /// 重新开始本次计时
    func restartCycle() {
        elapsed = 0
    }

    func pause(minutes: Int) {
        pausedUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
    }

    func pause(until date: Date) {
        pausedUntil = date
    }

    func resume() {
        pausedUntil = nil
    }

    func snooze(minutes: Int) {
        elapsed = max(0, intervalSeconds - TimeInterval(minutes * 60))
        pausedUntil = nil
    }

    /// 距离恢复还有多久（秒）
    var pausedRemaining: TimeInterval? {
        guard let until = pausedUntil else { return nil }
        let d = until.timeIntervalSinceNow
        return d > 0 ? d : nil
    }

    // MARK: - 锁屏与睡眠监听

    private func installLockObservers() {
        guard distributedObservers.isEmpty && workspaceObservers.isEmpty else { return }
        let dist = DistributedNotificationCenter.default()
        let lockNames: [(Notification.Name, Bool)] = [
            (Notification.Name("com.apple.screenIsLocked"), true),
            (Notification.Name("com.apple.screenIsUnlocked"), false),
            (Notification.Name("com.apple.screensaver.didstart"), true),
            (Notification.Name("com.apple.screensaver.didstop"), false)
        ]
        for (name, locked) in lockNames {
            let obs = dist.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.lockNotified = locked
                    self.handleLockTransition()
                }
            }
            distributedObservers.append(obs)
        }

        let ws = NSWorkspace.shared.notificationCenter
        let sleepObs = ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.screenAsleep = true
                self?.handleLockTransition()
            }
        }
        let wakeObs = ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.screenAsleep = false
                self?.handleLockTransition()
            }
        }
        let sysSleepObs = ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.screenAsleep = true
                self?.handleLockTransition()
            }
        }
        let sysWakeObs = ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.screenAsleep = false
                self?.handleLockTransition()
            }
        }
        let resignObs = ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.sessionInactive = true
                self?.handleLockTransition()
            }
        }
        let activeObs = ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.sessionInactive = false
                self?.handleLockTransition()
            }
        }
        workspaceObservers = [sleepObs, wakeObs, sysSleepObs, sysWakeObs, resignObs, activeObs]
    }

    private func removeLockObservers() {
        let dist = DistributedNotificationCenter.default()
        for obs in distributedObservers { dist.removeObserver(obs) }
        distributedObservers.removeAll()
        let ws = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { ws.removeObserver(obs) }
        workspaceObservers.removeAll()
    }

    private func refreshLockState(now: Date = Date()) {
        let cgLocked = systemLockQuery()
        if !cgLocked && lockNotified {
            // 若错过解锁通知但 CGSession 已解锁，自动修正状态
            lockNotified = false
        }
        handleLockTransition(now: now)
    }

    private func handleLockTransition(now: Date = Date()) {
        if isScreenLocked {
            if lockedAt == nil {
                lockedAt = now
                NSLog("[Pet] 检测到锁屏/休眠，暂停久坐提醒计时")
            }
        } else if let since = lockedAt {
            let away = now.timeIntervalSince(since)
            lockedAt = nil
            if away >= Self.unlockResetThreshold {
                elapsed = 0
                NSLog("[Pet] 屏幕已解锁（离开 %.0f 秒），自动重置本轮久坐计时", away)
            } else {
                NSLog("[Pet] 屏幕已解锁（离开 %.0f 秒），继续久坐提醒计时", away)
            }
        }
    }

    /// 通过 CoreGraphics 会话字典实时查询锁屏或非前台会话状态（兜底防漏通知）。
    nonisolated static func queryCGSessionLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool, locked { return true }
        if let lockedNum = dict["CGSSessionScreenIsLocked"] as? NSNumber, lockedNum.boolValue { return true }
        if let onConsole = dict["kCGSessionOnConsoleKey"] as? Bool, !onConsole { return true }
        if let onConsoleNum = dict["kCGSessionOnConsoleKey"] as? NSNumber, !onConsoleNum.boolValue { return true }
        return false
    }

    private func resetIfIntervalChanged(_ old: Preferences) {
        if old.intervalMinutes != prefs.intervalMinutes {
            elapsed = min(elapsed, intervalSeconds)
        }
    }

    private func rolloverDayIfNeeded(now: Date = Date()) {
        let key = Self.dayKey(now)
        if key != todayKey {
            todayKey = key
            todayCount = 0
        }
    }

    private static func dayKey(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}
