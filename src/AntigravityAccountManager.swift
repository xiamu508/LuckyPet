import CFNetwork
import Cocoa
import Foundation

/// 切号 / 恢复登录时同步的 Antigravity 宿主目标。
enum AntigravitySwitchTarget: String, Codable, CaseIterable, Sendable {
    case all
    case app
    case ide
    case cli

    var title: String {
        switch self {
        case .all: return "全部（App + IDE + CLI）"
        case .app: return "仅 Antigravity App"
        case .ide: return "仅 Antigravity IDE"
        case .cli: return "仅 Antigravity CLI"
        }
    }

    var shortTitle: String {
        switch self {
        case .all: return "全部宿主"
        case .app: return "App"
        case .ide: return "IDE"
        case .cli: return "CLI"
        }
    }
}

/// 已登录账号的精简元信息（刻意不解析、不保存、不展示任何额度与明文 Token）。
struct AntigravityAccount: Identifiable, Equatable, Sendable {
    let id: String
    let email: String
    let name: String?
    let disabled: Bool
    let banned: Bool
    let validationBlocked: Bool
    let tags: [String]
    let lastUsed: Int64

    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return email.split(separator: "@").first.map(String.init) ?? email
    }

    var isUnavailable: Bool {
        disabled || banned
    }
}

/// 单个宿主客户端（App / IDE / CLI）的当前登录状态。
struct AntigravityHostState: Equatable, Sendable {
    let target: AntigravitySwitchTarget
    let activeEmail: String?
    let isRunning: Bool
}

struct AntigravityCLIResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool

    var succeeded: Bool { !timedOut && exitCode == 0 }

    var errorSummary: String {
        if timedOut { return "执行超时" }
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !err.isEmpty { return err }
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty { return out }
        return "退出码 \(exitCode)"
    }
}

/// 可注入的短生命周期 `am` CLI 执行器（仅运行一次即退出，绝不启动 `am-gui` 后台进程）。
protocol AntigravityCLIRunning: Sendable {
    func resolveBinary(customPath: String) -> String?
    func run(binary: String, arguments: [String], timeout: TimeInterval) -> AntigravityCLIResult
}

struct SystemAntigravityCLIRunner: AntigravityCLIRunning {
    static let defaultCandidatePaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/Applications/Antigravity Manager.app/Contents/MacOS/am",
            "\(home)/Applications/Antigravity Manager.app/Contents/MacOS/am",
            "/opt/homebrew/bin/am",
            "/usr/local/bin/am",
            "\(home)/.local/bin/am"
        ]
    }()

    func resolveBinary(customPath: String) -> String? {
        let fm = FileManager.default
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded) {
                return expanded
            }
            let nested = URL(fileURLWithPath: expanded).appendingPathComponent("Contents/MacOS/am").path
            if fm.isExecutableFile(atPath: nested) {
                return nested
            }
        }
        for path in Self.defaultCandidatePaths where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func sanitizedEnvironment(base: [String: String] = ProcessInfo.processInfo.environment,
                                     injectSystemProxy: Bool = true) -> [String: String] {
        let stripKeys: Set<String> = [
            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
            "http_proxy", "https_proxy", "all_proxy", "no_proxy",
            "SSL_CERT_FILE", "CURL_CA_BUNDLE", "REQUESTS_CA_BUNDLE",
            "NODE_EXTRA_CA_CERTS", "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH",
            "AWS_CA_BUNDLE", "GIT_SSL_CAINFO", "PIP_CERT", "npm_config_cafile",
            "RPC_PROXY_DEST_OVERRIDE", "RPC_PROXY_HEADER_AS_EXTENSION",
            "ANTIGRAVITY_AGENT", "ANTIGRAVITY_CONVERSATION_ID",
            "ANTIGRAVITY_TRAJECTORY_ID", "ANTIGRAVITY_SOURCE_METADATA",
            "ANTIGRAVITY_LS_ADDRESS", "ANTIGRAVITY_CSRF_TOKEN",
            "ANTIGRAVITY_PROJECT_ID", "ANTIGRAVITY_AGENTAPI_EXE"
        ]
        var env = base.filter { !stripKeys.contains($0.key) }
        if injectSystemProxy, let proxy = currentMacOSSystemProxy() {
            if let http = proxy.httpURL {
                env["HTTP_PROXY"] = http
                env["http_proxy"] = http
            }
            if let https = proxy.httpsURL {
                env["HTTPS_PROXY"] = https
                env["https_proxy"] = https
            }
            if let noProxy = proxy.noProxy, !noProxy.isEmpty {
                env["NO_PROXY"] = noProxy
                env["no_proxy"] = noProxy
            }
        }
        return env
    }

    private struct MacOSSystemProxy {
        let httpURL: String?
        let httpsURL: String?
        let noProxy: String?
    }

    private static func currentMacOSSystemProxy() -> MacOSSystemProxy? {
        guard let unmanaged = CFNetworkCopySystemProxySettings(),
              let dict = unmanaged.takeRetainedValue() as? [String: Any] else {
            return nil
        }

        let httpEnabled = (dict[kCFNetworkProxiesHTTPEnable as String] as? NSNumber)?.intValue == 1
        let httpHost = dict[kCFNetworkProxiesHTTPProxy as String] as? String
        let httpPort = (dict[kCFNetworkProxiesHTTPPort as String] as? NSNumber)?.intValue

        let httpsEnabled = (dict[kCFNetworkProxiesHTTPSEnable as String] as? NSNumber)?.intValue == 1
        let httpsHost = dict[kCFNetworkProxiesHTTPSProxy as String] as? String
        let httpsPort = (dict[kCFNetworkProxiesHTTPSPort as String] as? NSNumber)?.intValue

        let httpURL: String? = (httpEnabled && httpHost != nil && (httpPort ?? 0) > 0)
            ? "http://\(httpHost!):\(httpPort!)"
            : nil
        let httpsURL: String? = (httpsEnabled && httpsHost != nil && (httpsPort ?? 0) > 0)
            ? "http://\(httpsHost!):\(httpsPort!)"
            : httpURL

        guard httpURL != nil || httpsURL != nil else { return nil }

        var bypass = ["localhost", "127.0.0.1", "::1"]
        if let exceptions = dict[kCFNetworkProxiesExceptionsList as String] as? [String] {
            for item in exceptions where !bypass.contains(item) {
                bypass.append(item)
            }
        }
        return MacOSSystemProxy(httpURL: httpURL, httpsURL: httpsURL, noProxy: bypass.joined(separator: ","))
    }

    func run(binary: String, arguments: [String], timeout: TimeInterval) -> AntigravityCLIResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments

        var env = Self.sanitizedEnvironment(injectSystemProxy: true)
        env["NO_COLOR"] = "1"
        env["CLICOLOR"] = "0"
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let outLock = NSLock()
        var outData = Data()
        var errData = Data()
        let readGroup = DispatchGroup()

        let readAll: (FileHandle, Bool) -> Void = { handle, isStdout in
            readGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                let data = handle.readDataToEndOfFile()
                outLock.lock()
                if isStdout { outData = data } else { errData = data }
                outLock.unlock()
                readGroup.leave()
            }
        }

        do {
            try process.run()
        } catch {
            return AntigravityCLIResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        readAll(stdoutPipe.fileHandleForReading, true)
        readAll(stderrPipe.fileHandleForReading, false)

        let finishSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finishSem.signal() }

        let waitResult = finishSem.wait(timeout: .now() + timeout)
        let timedOut = (waitResult == .timedOut)
        if timedOut {
            if process.isRunning { process.terminate() }
            _ = finishSem.wait(timeout: .now() + 1.5)
        }

        _ = readGroup.wait(timeout: .now() + 2.0)
        let stdoutText = String(data: outData, encoding: .utf8) ?? ""
        let stderrText = String(data: errData, encoding: .utf8) ?? ""
        return AntigravityCLIResult(
            exitCode: timedOut ? -1 : process.terminationStatus,
            stdout: stdoutText,
            stderr: stderrText,
            timedOut: timedOut
        )
    }
}

/// Antigravity 凭证保留与快捷切号管理器：
/// - 仅在需要时短时调用 `am` CLI，不启动 `am-gui` 后台常驻进程；
/// - 不查询、不轮询任何模型额度；
/// - 监听 Antigravity App / IDE 启动与系统唤醒，自动恢复已保留的登录凭证以避免重新登录；
/// - 在 LuckyPet 本地应用支持目录保留 0600 权限的凭证备份，防止凭证意外丢失。
@MainActor
final class AntigravityAccountManager {

    static let antigravityAppBundleID = "com.google.antigravity"
    static let antigravityIDEBundleID = "com.google.antigravity-ide"

    /// 超过该间隔未重新注入时，在打开 Antigravity 时刷新一次凭证（Google OAuth access_token 约 60 分钟过期）。
    nonisolated static let credentialRefreshWindow: TimeInterval = 45 * 60

    private let runner: AntigravityCLIRunning
    private let workerQueue = DispatchQueue(label: "com.jiean.luckypet.antigravity.cli", qos: .userInitiated)
    private let backupURL: URL
    private let appLauncher: @MainActor (AntigravitySwitchTarget) -> Bool

    private(set) var cliPath: String?
    private(set) var accounts: [AntigravityAccount] = []
    private(set) var hostStates: [AntigravitySwitchTarget: AntigravityHostState] = [:]
    private(set) var preferredAccountID: String?
    private(set) var preferredAccountEmail: String?
    private(set) var switchTarget: AntigravitySwitchTarget = .all
    private(set) var keepLoginEnabled: Bool = true
    private(set) var autoBackupEnabled: Bool = true
    private(set) var disableAMBackground: Bool = true
    private(set) var customCLIPath: String = ""

    private(set) var isBusy: Bool = false
    private(set) var busyMessage: String?
    private(set) var lastStatusMessage: String?
    private(set) var lastErrorMessage: String?
    private(set) var lastSyncDate: Date?
    private(set) var lastBackupDate: Date?
    private(set) var isAMGUIRunning: Bool = false

    private var lastAutoEnsureAt: [AntigravitySwitchTarget: Date] = [:]
    private var lastCredentialInjectAt: [AntigravitySwitchTarget: Date] = [:]
    private var hasAppliedNoBackgroundConfig = false
    private var observers: [NSObjectProtocol] = []
    private var observersInstalled = false

    var onChange: (() -> Void)?
    var onPreferredAccountAdopted: ((String, String) -> Void)?
    var onActionFeedback: ((String, Bool) -> Void)?

    init(runner: AntigravityCLIRunning = SystemAntigravityCLIRunner(),
         backupURL: URL? = nil,
         appLauncher: (@MainActor (AntigravitySwitchTarget) -> Bool)? = nil) {
        self.runner = runner
        self.backupURL = backupURL ?? Preferences.storePath
            .deletingLastPathComponent()
            .appendingPathComponent("antigravity_accounts_backup.json")
        self.appLauncher = appLauncher ?? { target in
            Self.openAntigravityHost(target)
        }
        refreshBackupMetadata()
    }

    var isAntigravityAppInstalled: Bool {
        Self.resolveHostAppURL(for: .app) != nil
    }

    var isAntigravityIDEInstalled: Bool {
        Self.resolveHostAppURL(for: .ide) != nil
    }

    static func resolveHostAppURL(for target: AntigravitySwitchTarget) -> URL? {
        let bundleID: String
        let fallbackPath: String
        switch target {
        case .app, .all, .cli:
            bundleID = antigravityAppBundleID
            fallbackPath = "/Applications/Antigravity.app"
        case .ide:
            bundleID = antigravityIDEBundleID
            fallbackPath = "/Applications/Antigravity IDE.app"
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url
        }
        if FileManager.default.fileExists(atPath: fallbackPath) {
            return URL(fileURLWithPath: fallbackPath)
        }
        return nil
    }

    private static func openAntigravityHost(_ target: AntigravitySwitchTarget) -> Bool {
        guard let appURL = resolveHostAppURL(for: target) else { return false }
        // 使用干净的环境变量启动（清除可能继承的临时代理/临时证书变量，并读取当前 macOS 系统代理）。
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", appURL.path]
        process.environment = SystemAntigravityCLIRunner.sanitizedEnvironment(injectSystemProxy: true)
        do {
            try process.run()
            return true
        } catch {
            NSLog("[Antigravity] 启动 %@ 失败: %@", appURL.lastPathComponent, error.localizedDescription)
            return false
        }
    }

    var isCLIAvailable: Bool { cliPath != nil }

    var backupFileExists: Bool {
        FileManager.default.fileExists(atPath: backupURL.path)
    }

    var backupFilePath: String { backupURL.path }

    /// 当前优先显示的活跃账号（优先匹配宿主活跃邮箱，其次记住的首选账号，再次列表首个可用账号）。
    var activeAccount: AntigravityAccount? {
        if let email = currentEffectiveEmail,
           let match = accounts.first(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            return match
        }
        if let id = preferredAccountID,
           let match = accounts.first(where: { $0.id == id }) {
            return match
        }
        if let email = preferredAccountEmail,
           let match = accounts.first(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            return match
        }
        return accounts.first(where: { !$0.isUnavailable }) ?? accounts.first
    }

    /// 优先按所选目标（或 App → IDE → CLI）读取当前宿主登录邮箱。
    var currentEffectiveEmail: String? {
        switch switchTarget {
        case .app, .ide, .cli:
            return hostStates[switchTarget]?.activeEmail ?? preferredAccountEmail
        case .all:
            return hostStates[.app]?.activeEmail
                ?? hostStates[.ide]?.activeEmail
                ?? hostStates[.cli]?.activeEmail
                ?? preferredAccountEmail
        }
    }

    /// 摘要展示当前哪些宿主已经对齐到目标账号。
    func syncedHostsSummary(for email: String) -> String {
        let targets: [AntigravitySwitchTarget] = [.app, .ide, .cli]
        let matched = targets.filter {
            hostStates[$0]?.activeEmail?.caseInsensitiveCompare(email) == .orderedSame
        }
        if matched.isEmpty { return "未同步到宿主" }
        return matched.map(\.shortTitle).joined(separator: " · ")
    }

    var hasLoggedOutTarget: Bool {
        guard !accounts.isEmpty, !hostStates.isEmpty else { return false }
        let targets: [AntigravitySwitchTarget] = switchTarget == .all ? [.app, .ide] : [switchTarget]
        return targets.contains { hostStates[$0]?.activeEmail == nil }
    }

    // MARK: - 配置与生命周期

    func configure(from prefs: Preferences, triggerRefresh: Bool = false) {
        let oldCustomPath = customCLIPath
        keepLoginEnabled = prefs.antigravityKeepLoginEnabled
        autoBackupEnabled = prefs.antigravityAutoBackupCredentials
        disableAMBackground = prefs.antigravityDisableAMBackground
        switchTarget = AntigravitySwitchTarget(rawValue: prefs.antigravitySwitchTarget) ?? .all
        customCLIPath = prefs.antigravityCLIPath
        preferredAccountID = prefs.antigravityPreferredAccountID
        preferredAccountEmail = prefs.antigravityPreferredAccountEmail
        cliPath = runner.resolveBinary(customPath: customCLIPath)
        isAMGUIRunning = Self.detectAMGUIRunning()
        refreshBackupMetadata()

        installWorkspaceObserversIfNeeded()
        onChange?()

        if triggerRefresh || oldCustomPath != customCLIPath {
            refresh(silent: true, restoreIfEmpty: true, ensureKeepLogin: keepLoginEnabled)
        }
    }

    func stop() {
        let nc = NSWorkspace.shared.notificationCenter
        for token in observers { nc.removeObserver(token) }
        observers.removeAll()
        observersInstalled = false
    }

    private func installWorkspaceObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let nc = NSWorkspace.shared.notificationCenter

        let launchHandler: @Sendable (Notification) -> Void = { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let bundleID = app.bundleIdentifier ?? ""
            let appName = app.localizedName ?? ""
            Task { @MainActor [weak self] in
                self?.handleApplicationEvent(bundleID: bundleID, appName: appName)
            }
        }

        observers.append(nc.addObserver(forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: nil, using: launchHandler))
        observers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil, using: launchHandler))
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWake()
            }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let running = Self.detectAMGUIRunning()
                if running != self.isAMGUIRunning {
                    self.isAMGUIRunning = running
                    self.onChange?()
                }
            }
        })
    }

    private func handleApplicationEvent(bundleID: String, appName: String) {
        isAMGUIRunning = Self.detectAMGUIRunning()
        guard keepLoginEnabled, isCLIAvailable else { return }

        let targetHost: AntigravitySwitchTarget?
        if bundleID == Self.antigravityAppBundleID || appName == "Antigravity" {
            targetHost = .app
        } else if bundleID == Self.antigravityIDEBundleID || appName == "Antigravity IDE" {
            targetHost = .ide
        } else {
            targetHost = nil
        }

        guard let host = targetHost else { return }
        guard shouldManageHost(host) else { return }

        // 短时间内防抖，避免 willLaunch + didLaunch 重复注入
        let now = Date()
        if let last = lastAutoEnsureAt[host], now.timeIntervalSince(last) < 20 {
            return
        }
        lastAutoEnsureAt[host] = now
        NSLog("[Antigravity] 检测到 %@ 启动，检查并保持登录凭证", host.shortTitle)
        ensureLoginForHost(host)
    }

    private func handleSystemWake() {
        guard keepLoginEnabled, isCLIAvailable else { return }
        // 唤醒后等待网络就绪再静默核对登录状态
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.refresh(silent: true, restoreIfEmpty: true, ensureKeepLogin: true)
        }
    }

    private func shouldManageHost(_ host: AntigravitySwitchTarget) -> Bool {
        switchTarget == .all || switchTarget == host
    }

    // MARK: - 核心操作：刷新 / 切号 / 恢复登录 / 备份 / 停用后台

    func refresh(silent: Bool = false,
                 restoreIfEmpty: Bool = true,
                 ensureKeepLogin: Bool = false,
                 completion: ((Bool) -> Void)? = nil) {
        cliPath = runner.resolveBinary(customPath: customCLIPath)
        isAMGUIRunning = Self.detectAMGUIRunning()
        guard let binary = cliPath else {
            lastErrorMessage = "未检测到 am CLI（请安装 Antigravity Manager 或在设置中指定路径）"
            onChange?()
            completion?(false)
            return
        }
        if isBusy {
            completion?(false)
            return
        }

        let shouldDisableBG = disableAMBackground && !hasAppliedNoBackgroundConfig
        let backupPath = backupURL.path
        let shouldAutoBackup = autoBackupEnabled
        let canAutoRestoreBackup = restoreIfEmpty && backupFileExists
        let runner = self.runner

        if !silent {
            isBusy = true
            busyMessage = "正在读取账号列表…"
            lastErrorMessage = nil
            onChange?()
        }

        workerQueue.async { [weak self] in
            if shouldDisableBG {
                _ = runner.run(
                    binary: binary,
                    arguments: ["config", "--quota-polling", "off", "--auto-switch", "off",
                                "--tray", "off", "--close-to-tray", "off", "--quiet-autostart", "off"],
                    timeout: 10
                )
            }

            var listRes = runner.run(binary: binary, arguments: ["list", "--json"], timeout: 12)
            var parsedAccounts = listRes.succeeded ? Self.parseAccountsJSON(listRes.stdout) : []
            var restoredFromBackup = false

            if parsedAccounts.isEmpty && canAutoRestoreBackup {
                let importRes = runner.run(binary: binary, arguments: ["import", "-o", backupPath], timeout: 15)
                if importRes.succeeded {
                    restoredFromBackup = true
                    listRes = runner.run(binary: binary, arguments: ["list", "--json"], timeout: 12)
                    parsedAccounts = listRes.succeeded ? Self.parseAccountsJSON(listRes.stdout) : []
                }
            }

            let currentRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let parsedHosts = currentRes.succeeded ? Self.parseCurrentOutput(currentRes.stdout) : [:]

            if shouldAutoBackup && !parsedAccounts.isEmpty {
                let exportRes = runner.run(binary: binary, arguments: ["export", "-o", backupPath], timeout: 12)
                if exportRes.succeeded {
                    Self.restrictFilePermissions(atPath: backupPath)
                }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.busyMessage = nil
                if shouldDisableBG { self.hasAppliedNoBackgroundConfig = true }
                self.isAMGUIRunning = Self.detectAMGUIRunning()

                if listRes.succeeded {
                    self.accounts = parsedAccounts
                    self.hostStates = parsedHosts
                    self.lastSyncDate = Date()
                    self.lastErrorMessage = nil
                    self.refreshBackupMetadata()
                    if restoredFromBackup {
                        self.lastStatusMessage = "已从本地备份自动恢复 \(parsedAccounts.count) 个账号凭证"
                    }
                    self.adoptPreferredAccountIfNeeded()
                    self.onChange?()
                    completion?(true)

                    if ensureKeepLogin && self.keepLoginEnabled {
                        self.checkAndRestoreLoggedOutHosts()
                    }
                } else {
                    self.lastErrorMessage = "读取账号失败：\(listRes.errorSummary)"
                    self.onChange?()
                    completion?(false)
                }
            }
        }
    }

    /// 一键无感切号（默认不强制重启宿主应用）。
    func switchAccount(_ account: AntigravityAccount,
                       target: AntigravitySwitchTarget? = nil,
                       showFeedback: Bool = true,
                       completion: ((Bool, String) -> Void)? = nil) {
        cliPath = runner.resolveBinary(customPath: customCLIPath)
        guard let binary = cliPath else {
            let msg = "未找到 am CLI，无法切换账号"
            lastErrorMessage = msg
            onChange?()
            completion?(false, msg)
            return
        }
        guard !isBusy else {
            completion?(false, "正在执行其他账号操作，请稍候")
            return
        }

        let effectiveTarget = target ?? switchTarget
        let backupPath = backupURL.path
        let shouldAutoBackup = autoBackupEnabled
        let runner = self.runner

        isBusy = true
        busyMessage = "正在切换到 \(account.displayName)…"
        lastErrorMessage = nil
        onChange?()

        workerQueue.async { [weak self] in
            let switchRes = runner.run(
                binary: binary,
                arguments: ["switch", "--target", effectiveTarget.rawValue, account.id],
                timeout: 18
            )
            let currentRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let parsedHosts = currentRes.succeeded ? Self.parseCurrentOutput(currentRes.stdout) : [:]
            if switchRes.succeeded && shouldAutoBackup {
                let exportRes = runner.run(binary: binary, arguments: ["export", "-o", backupPath], timeout: 12)
                if exportRes.succeeded { Self.restrictFilePermissions(atPath: backupPath) }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.busyMessage = nil
                self.isAMGUIRunning = Self.detectAMGUIRunning()

                if switchRes.succeeded {
                    self.hostStates = parsedHosts
                    self.lastSyncDate = Date()
                    self.preferredAccountID = account.id
                    self.preferredAccountEmail = account.email
                    self.recordInjectTimestamp(for: effectiveTarget)
                    self.refreshBackupMetadata()
                    let msg = "已切换到 \(account.displayName)（\(effectiveTarget.shortTitle)）"
                    self.lastStatusMessage = msg
                    self.lastErrorMessage = nil
                    self.onPreferredAccountAdopted?(account.id, account.email)
                    self.onChange?()
                    if showFeedback { self.onActionFeedback?(msg, true) }
                    completion?(true, msg)
                } else {
                    let msg = "切换失败：\(switchRes.errorSummary)"
                    self.lastErrorMessage = msg
                    self.onChange?()
                    if showFeedback { self.onActionFeedback?(msg, false) }
                    completion?(false, msg)
                }
            }
        }
    }

    /// 先同步当前记住账号的新鲜登录凭证，再启动（或切到前台）Antigravity App / IDE。
    /// 即使离线导致续签失败，也仍会正常拉起应用，不阻塞日常使用。
    func launchAntigravity(target: AntigravitySwitchTarget = .app,
                           showFeedback: Bool = true,
                           completion: ((Bool, String) -> Void)? = nil) {
        let host: AntigravitySwitchTarget = (target == .ide) ? .ide : .app
        let hostName = host == .ide ? "Antigravity IDE" : "Antigravity"

        cliPath = runner.resolveBinary(customPath: customCLIPath)
        guard keepLoginEnabled, let binary = cliPath, let account = activeAccount, !isBusy else {
            let launched = appLauncher(host)
            let msg = launched ? "已启动 \(hostName)" : "未找到 \(hostName)，请确认已安装"
            if launched {
                lastStatusMessage = msg
                lastErrorMessage = nil
            } else {
                lastErrorMessage = msg
            }
            onChange?()
            if showFeedback { onActionFeedback?(msg, launched) }
            completion?(launched, msg)
            return
        }

        let accountID = account.id
        let accountName = account.displayName
        let runner = self.runner
        let backupPath = backupURL.path
        let shouldAutoBackup = autoBackupEnabled

        isBusy = true
        busyMessage = "正在同步凭证并启动 \(hostName)…"
        lastErrorMessage = nil
        onChange?()

        workerQueue.async { [weak self] in
            let switchRes = runner.run(
                binary: binary,
                arguments: ["switch", "--target", host.rawValue, accountID],
                timeout: 15
            )
            let currentRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let parsedHosts = currentRes.succeeded ? Self.parseCurrentOutput(currentRes.stdout) : [:]
            if switchRes.succeeded && shouldAutoBackup {
                let exportRes = runner.run(binary: binary, arguments: ["export", "-o", backupPath], timeout: 12)
                if exportRes.succeeded { Self.restrictFilePermissions(atPath: backupPath) }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.busyMessage = nil
                if !parsedHosts.isEmpty {
                    self.hostStates = parsedHosts
                    self.lastSyncDate = Date()
                }
                if switchRes.succeeded {
                    let now = Date()
                    self.lastAutoEnsureAt[host] = now
                    self.lastCredentialInjectAt[host] = now
                    self.refreshBackupMetadata()
                }

                let launched = self.appLauncher(host)
                let msg: String
                if launched && switchRes.succeeded {
                    msg = "已同步 \(accountName) 凭证并启动 \(hostName)"
                    self.lastStatusMessage = msg
                    self.lastErrorMessage = nil
                } else if launched {
                    msg = "已启动 \(hostName)（凭证续签未完成：\(switchRes.errorSummary)）"
                    self.lastStatusMessage = "已启动 \(hostName)"
                    self.lastErrorMessage = "凭证续签未完成（可能离线），联网后点「恢复登录」即可"
                } else {
                    msg = "未找到 \(hostName)，请确认已安装"
                    self.lastErrorMessage = msg
                }
                self.onChange?()
                if showFeedback { self.onActionFeedback?(msg, launched) }
                completion?(launched, msg)
            }
        }
    }

    /// 手动立即恢复/重新注入当前记住的账号凭证（避免重新登录）。
    func restoreCurrentLogin(target: AntigravitySwitchTarget? = nil,
                             showFeedback: Bool = true,
                             completion: ((Bool, String) -> Void)? = nil) {
        if let account = activeAccount {
            switchAccount(account, target: target, showFeedback: showFeedback, completion: completion)
            return
        }
        // 若尚未加载列表，先刷新再恢复
        refresh(silent: false, restoreIfEmpty: true, ensureKeepLogin: false) { [weak self] ok in
            guard let self else { return }
            if ok, let account = self.activeAccount {
                self.switchAccount(account, target: target, showFeedback: showFeedback, completion: completion)
            } else {
                let msg = "暂无可恢复的已登录账号，请先添加账号"
                self.lastErrorMessage = msg
                self.onChange?()
                completion?(false, msg)
            }
        }
    }

    /// 通过 `am login` 在浏览器中直接添加新账号（无需启动 `am-gui`）。
    func loginNewAccount(completion: ((Bool, String) -> Void)? = nil) {
        cliPath = runner.resolveBinary(customPath: customCLIPath)
        guard let binary = cliPath else {
            let msg = "未找到 am CLI，无法登录新账号"
            lastErrorMessage = msg
            onChange?()
            completion?(false, msg)
            return
        }
        guard !isBusy else {
            completion?(false, "正在执行其他账号操作，请稍候")
            return
        }

        let backupPath = backupURL.path
        let shouldAutoBackup = autoBackupEnabled
        let runner = self.runner

        isBusy = true
        busyMessage = "请在浏览器完成 Google 登录…"
        lastErrorMessage = nil
        onChange?()

        workerQueue.async { [weak self] in
            let loginRes = runner.run(binary: binary, arguments: ["login"], timeout: 180)
            let listRes = runner.run(binary: binary, arguments: ["list", "--json"], timeout: 12)
            let currentRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let parsedAccounts = listRes.succeeded ? Self.parseAccountsJSON(listRes.stdout) : []
            let parsedHosts = currentRes.succeeded ? Self.parseCurrentOutput(currentRes.stdout) : [:]
            if loginRes.succeeded && shouldAutoBackup && !parsedAccounts.isEmpty {
                let exportRes = runner.run(binary: binary, arguments: ["export", "-o", backupPath], timeout: 12)
                if exportRes.succeeded { Self.restrictFilePermissions(atPath: backupPath) }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.busyMessage = nil
                if listRes.succeeded {
                    self.accounts = parsedAccounts
                    self.hostStates = parsedHosts
                    self.lastSyncDate = Date()
                    self.refreshBackupMetadata()
                    self.adoptPreferredAccountIfNeeded()
                }
                if loginRes.succeeded {
                    let msg = "新账号登录完成，当前共 \(self.accounts.count) 个账号"
                    self.lastStatusMessage = msg
                    self.lastErrorMessage = nil
                    self.onChange?()
                    self.onActionFeedback?(msg, true)
                    completion?(true, msg)
                } else {
                    let msg = "添加账号未完成：\(loginRes.errorSummary)"
                    self.lastErrorMessage = msg
                    self.onChange?()
                    completion?(false, msg)
                }
            }
        }
    }

    /// 立即将账号凭证导出到 LuckyPet 本地目录（0600 权限）。
    func backupCredentialsNow(completion: ((Bool, String) -> Void)? = nil) {
        cliPath = runner.resolveBinary(customPath: customCLIPath)
        guard let binary = cliPath else {
            completion?(false, "未找到 am CLI")
            return
        }
        guard !isBusy else {
            completion?(false, "正在执行其他操作")
            return
        }
        let backupPath = backupURL.path
        let runner = self.runner

        isBusy = true
        busyMessage = "正在备份登录凭证…"
        lastErrorMessage = nil
        onChange?()

        workerQueue.async { [weak self] in
            let res = runner.run(binary: binary, arguments: ["export", "-o", backupPath], timeout: 12)
            if res.succeeded { Self.restrictFilePermissions(atPath: backupPath) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.busyMessage = nil
                if res.succeeded {
                    self.refreshBackupMetadata()
                    let msg = "已在 LuckyPet 本地保留登录凭证备份"
                    self.lastStatusMessage = msg
                    self.lastErrorMessage = nil
                    self.onChange?()
                    completion?(true, msg)
                } else {
                    let msg = "凭证备份失败：\(res.errorSummary)"
                    self.lastErrorMessage = msg
                    self.onChange?()
                    completion?(false, msg)
                }
            }
        }
    }

    /// 从 LuckyPet 本地备份恢复凭证到 `am` 账号库。
    func restoreCredentialsFromBackup(completion: ((Bool, String) -> Void)? = nil) {
        cliPath = runner.resolveBinary(customPath: customCLIPath)
        guard let binary = cliPath else {
            completion?(false, "未找到 am CLI")
            return
        }
        guard backupFileExists else {
            let msg = "尚未生成本地凭证备份"
            lastErrorMessage = msg
            onChange?()
            completion?(false, msg)
            return
        }
        guard !isBusy else {
            completion?(false, "正在执行其他操作")
            return
        }

        let backupPath = backupURL.path
        let runner = self.runner
        isBusy = true
        busyMessage = "正在从本地备份恢复凭证…"
        lastErrorMessage = nil
        onChange?()

        workerQueue.async { [weak self] in
            let importRes = runner.run(binary: binary, arguments: ["import", "-o", backupPath], timeout: 15)
            let listRes = runner.run(binary: binary, arguments: ["list", "--json"], timeout: 12)
            let currentRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let parsedAccounts = listRes.succeeded ? Self.parseAccountsJSON(listRes.stdout) : []
            let parsedHosts = currentRes.succeeded ? Self.parseCurrentOutput(currentRes.stdout) : [:]
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                self.busyMessage = nil
                if importRes.succeeded {
                    if listRes.succeeded {
                        self.accounts = parsedAccounts
                        self.hostStates = parsedHosts
                    }
                    self.lastSyncDate = Date()
                    self.adoptPreferredAccountIfNeeded()
                    let msg = "已从本地备份恢复 \(self.accounts.count) 个账号凭证"
                    self.lastStatusMessage = msg
                    self.lastErrorMessage = nil
                    self.onChange?()
                    completion?(true, msg)
                } else {
                    let msg = "恢复备份失败：\(importRes.errorSummary)"
                    self.lastErrorMessage = msg
                    self.onChange?()
                    completion?(false, msg)
                }
            }
        }
    }

    /// 关闭 Antigravity Manager 的托盘常驻、开机自启与额度轮询，并退出正在运行的 `am-gui`。
    func disableAMBackgroundNow(stopRunningGUI: Bool = true, completion: ((Bool, String) -> Void)? = nil) {
        if stopRunningGUI {
            Self.terminateRunningAMGUI()
        }
        cliPath = runner.resolveBinary(customPath: customCLIPath)
        guard let binary = cliPath else {
            isAMGUIRunning = Self.detectAMGUIRunning()
            onChange?()
            completion?(false, "未找到 am CLI")
            return
        }
        let runner = self.runner
        workerQueue.async { [weak self] in
            let res = runner.run(
                binary: binary,
                arguments: ["config", "--quota-polling", "off", "--auto-switch", "off",
                            "--tray", "off", "--close-to-tray", "off", "--quiet-autostart", "off"],
                timeout: 10
            )
            DispatchQueue.main.async {
                guard let self else { return }
                self.hasAppliedNoBackgroundConfig = res.succeeded
                self.isAMGUIRunning = Self.detectAMGUIRunning()
                if res.succeeded {
                    let msg = "已关闭 AM 后台常驻与额度轮询"
                    self.lastStatusMessage = msg
                    self.lastErrorMessage = nil
                    self.onChange?()
                    completion?(true, msg)
                } else {
                    let msg = "更新 AM 配置失败：\(res.errorSummary)"
                    self.lastErrorMessage = msg
                    self.onChange?()
                    completion?(false, msg)
                }
            }
        }
    }

    // MARK: - 自动防掉登（静默后台核对）

    private func ensureLoginForHost(_ host: AntigravitySwitchTarget) {
        guard let binary = cliPath, let account = activeAccount else { return }
        let accountID = account.id
        let accountEmail = account.email
        let accountName = account.displayName
        let lastInject = lastCredentialInjectAt[host]
        let runner = self.runner

        workerQueue.async { [weak self] in
            let currentRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let hosts = currentRes.succeeded ? Self.parseCurrentOutput(currentRes.stdout) : [:]
            let activeEmail = hosts[host]?.activeEmail
            let isMismatch = (activeEmail == nil) ||
                (activeEmail?.caseInsensitiveCompare(accountEmail) != .orderedSame)
            let isStale = lastInject.map { Date().timeIntervalSince($0) >= Self.credentialRefreshWindow } ?? true

            guard isMismatch || isStale else {
                DispatchQueue.main.async {
                    self?.hostStates = hosts
                    self?.onChange?()
                }
                return
            }

            let switchRes = runner.run(
                binary: binary,
                arguments: ["switch", "--target", host.rawValue, accountID],
                timeout: 18
            )
            let updatedRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let updatedHosts = updatedRes.succeeded ? Self.parseCurrentOutput(updatedRes.stdout) : hosts

            DispatchQueue.main.async {
                guard let self else { return }
                self.hostStates = updatedHosts
                self.lastSyncDate = Date()
                if switchRes.succeeded {
                    self.lastCredentialInjectAt[host] = Date()
                    let msg = "已为 \(host.shortTitle) 自动保持 \(accountName) 登录"
                    self.lastStatusMessage = msg
                    self.lastErrorMessage = nil
                    self.onChange?()
                    if isMismatch {
                        self.onActionFeedback?(msg, true)
                    }
                }
            }
        }
    }

    private func checkAndRestoreLoggedOutHosts() {
        guard let binary = cliPath, let account = activeAccount else { return }
        let targets: [AntigravitySwitchTarget] = switchTarget == .all ? [.app, .ide] : [switchTarget]
        let missingTargets = targets.filter { hostStates[$0]?.activeEmail == nil }
        guard !missingTargets.isEmpty else { return }

        let targetArg = missingTargets.count > 1 ? AntigravitySwitchTarget.all.rawValue : missingTargets[0].rawValue
        let accountID = account.id
        let accountName = account.displayName
        let runner = self.runner

        workerQueue.async { [weak self] in
            let switchRes = runner.run(binary: binary, arguments: ["switch", "--target", targetArg, accountID], timeout: 18)
            let currentRes = runner.run(binary: binary, arguments: ["current"], timeout: 10)
            let updatedHosts = currentRes.succeeded ? Self.parseCurrentOutput(currentRes.stdout) : [:]

            DispatchQueue.main.async {
                guard let self else { return }
                if switchRes.succeeded {
                    self.hostStates = updatedHosts
                    self.lastSyncDate = Date()
                    for t in missingTargets { self.lastCredentialInjectAt[t] = Date() }
                    let msg = "已自动恢复 \(accountName) 登录凭证"
                    self.lastStatusMessage = msg
                    self.onChange?()
                    self.onActionFeedback?(msg, true)
                }
            }
        }
    }

    private func adoptPreferredAccountIfNeeded() {
        guard preferredAccountEmail == nil || preferredAccountID == nil else { return }
        guard let chosen = activeAccount else { return }
        preferredAccountID = chosen.id
        preferredAccountEmail = chosen.email
        onPreferredAccountAdopted?(chosen.id, chosen.email)
    }

    private func recordInjectTimestamp(for target: AntigravitySwitchTarget) {
        let now = Date()
        if target == .all {
            lastCredentialInjectAt[.app] = now
            lastCredentialInjectAt[.ide] = now
            lastCredentialInjectAt[.cli] = now
        } else {
            lastCredentialInjectAt[target] = now
        }
    }

    private func refreshBackupMetadata() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: backupURL.path),
              let modified = attrs[.modificationDate] as? Date else {
            lastBackupDate = nil
            return
        }
        lastBackupDate = modified
    }

    // MARK: - 进程检测与文件权限

    static func detectAMGUIRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            if app.isTerminated { return false }
            let name = app.localizedName ?? ""
            let execName = app.executableURL?.lastPathComponent ?? ""
            let bundleID = app.bundleIdentifier ?? ""
            return execName == "am-gui"
                || name == "Antigravity Manager"
                || bundleID.lowercased().contains("antigravity-manager")
                || bundleID.lowercased().contains("antigravity.manager")
        }
    }

    static func terminateRunningAMGUI() {
        for app in NSWorkspace.shared.runningApplications {
            if app.isTerminated { continue }
            let name = app.localizedName ?? ""
            let execName = app.executableURL?.lastPathComponent ?? ""
            let bundleID = app.bundleIdentifier ?? ""
            if execName == "am-gui"
                || name == "Antigravity Manager"
                || bundleID.lowercased().contains("antigravity-manager")
                || bundleID.lowercased().contains("antigravity.manager") {
                app.terminate()
            }
        }
    }

    nonisolated private static func restrictFilePermissions(atPath path: String) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    // MARK: - 纯函数解析器（供单元测试覆盖）

    /// 仅解析账号身份字段，彻底忽略 `quota` 与 `token` 字段。
    nonisolated static func parseAccountsJSON(_ jsonText: String) -> [AntigravityAccount] {
        guard let start = jsonText.firstIndex(of: "["),
              let end = jsonText.lastIndex(of: "]"),
              start <= end else { return [] }
        let slice = String(jsonText[start...end])
        guard let data = slice.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var result: [AntigravityAccount] = []
        for item in raw {
            guard let id = item["id"] as? String,
                  let email = item["email"] as? String,
                  !id.isEmpty, !email.isEmpty else { continue }
            let name = item["name"] as? String
            let disabled = (item["disabled"] as? Bool) ?? false
            let banned = (item["banned"] as? Bool) ?? false
            let validationBlocked = (item["validation_blocked"] as? Bool) ?? false
            let tags = (item["tags"] as? [String]) ?? []
            let lastUsed = (item["last_used"] as? NSNumber)?.int64Value ?? 0
            result.append(AntigravityAccount(
                id: id,
                email: email,
                name: name,
                disabled: disabled,
                banned: banned,
                validationBlocked: validationBlocked,
                tags: tags,
                lastUsed: lastUsed
            ))
        }
        return result
    }

    /// 解析 `am current` 的表格输出，提取 App / IDE / CLI 三个宿主的当前激活邮箱。
    nonisolated static func parseCurrentOutput(_ output: String) -> [AntigravitySwitchTarget: AntigravityHostState] {
        var states: [AntigravitySwitchTarget: AntigravityHostState] = [:]
        let lines = output.components(separatedBy: .newlines)
        for line in lines {
            guard line.contains("┆") || line.contains("|") else { continue }
            let separator: Character = line.contains("┆") ? "┆" : "|"
            let stripped = line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "│|")))
            let cols = stripped.split(separator: separator, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard cols.count >= 3 else { continue }

            let hostCol = cols[0].lowercased()
            let accountCol = cols[1]
            let runningCol = cols[2]
            let descCol = cols.count >= 4 ? cols[3].lowercased() : ""

            let target: AntigravitySwitchTarget?
            if descCol.contains("target: app") || hostCol.contains("antigravity app") {
                target = .app
            } else if descCol.contains("target: ide") || hostCol.contains("antigravity ide") {
                target = .ide
            } else if descCol.contains("target: cli") || hostCol.contains("antigravity cli") {
                target = .cli
            } else {
                target = nil
            }

            guard let resolvedTarget = target else { continue }
            let email: String? = (accountCol.isEmpty || accountCol == "-" || accountCol == "none" || accountCol.lowercased() == "active account")
                ? nil
                : accountCol
            let isRunning = runningCol.localizedCaseInsensitiveContains("yes")
                || runningCol.localizedCaseInsensitiveContains("ready")
                || runningCol.contains("🟢")
            states[resolvedTarget] = AntigravityHostState(
                target: resolvedTarget,
                activeEmail: email,
                isRunning: isRunning
            )
        }
        return states
    }
}
