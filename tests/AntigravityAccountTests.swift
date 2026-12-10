import Cocoa
import Foundation

final class MockAntigravityCLIRunner: AntigravityCLIRunning, @unchecked Sendable {
    private let lock = NSLock()
    var binaryPath: String? = "/mock/bin/am"
    var invocations: [[String]] = []
    var accountsJSON: String = "[]"
    var currentOutput: String = ""
    var switchExitCode: Int32 = 0
    var importRestoresJSON: String? = nil

    func resolveBinary(customPath: String) -> String? {
        return binaryPath
    }

    func run(binary: String, arguments: [String], timeout: TimeInterval) -> AntigravityCLIResult {
        lock.lock()
        invocations.append(arguments)
        let cmd = arguments.first ?? ""
        switch cmd {
        case "list":
            let out = accountsJSON
            lock.unlock()
            return AntigravityCLIResult(exitCode: 0, stdout: out, stderr: "", timedOut: false)
        case "current":
            let out = currentOutput
            lock.unlock()
            return AntigravityCLIResult(exitCode: 0, stdout: out, stderr: "", timedOut: false)
        case "export":
            let outIndex = arguments.firstIndex(of: "-o").map { $0 + 1 }
            let outPath = outIndex.flatMap { $0 < arguments.count ? arguments[$0] : nil }
            let snapshot = accountsJSON
            lock.unlock()
            if let outPath {
                try? snapshot.write(toFile: outPath, atomically: true, encoding: .utf8)
            }
            return AntigravityCLIResult(exitCode: 0, stdout: "exported", stderr: "", timedOut: false)
        case "import":
            if let restored = importRestoresJSON {
                accountsJSON = restored
            }
            lock.unlock()
            return AntigravityCLIResult(exitCode: 0, stdout: "imported", stderr: "", timedOut: false)
        case "switch":
            let code = switchExitCode
            if code == 0 {
                // 模拟切换成功后宿主全部对齐到新账号
                let targetEmail = arguments.last == "acc-2" ? "work@example.com" : "main@example.com"
                currentOutput = """
                │ Antigravity App (Classic) ┆ \(targetEmail) ┆ 🟢 Yes (v2.39.0) ┆ Official Desktop App (Target: app)          │
                │ Antigravity IDE           ┆ \(targetEmail) ┆ ⚪ No (v2.10.0)  ┆ VSCode-based IDE (Target: ide)              │
                │ Antigravity CLI (agy)     ┆ \(targetEmail) ┆ 🟢 Ready         ┆ Standalone Terminal CLI (Target: cli / agy) │
                """
            }
            lock.unlock()
            return AntigravityCLIResult(exitCode: code, stdout: code == 0 ? "switched" : "", stderr: code == 0 ? "" : "mock fail", timedOut: false)
        case "config":
            lock.unlock()
            return AntigravityCLIResult(exitCode: 0, stdout: "ok", stderr: "", timedOut: false)
        default:
            lock.unlock()
            return AntigravityCLIResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
        }
    }

    func recordedInvocations() -> [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return invocations
    }
}

@main
struct AntigravityAccountTests {
    @MainActor
    static func main() {
        let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory(),
                         isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        testJSONAndCurrentParsing()
        testPreferencesBackwardCompatibility()
        testRefreshAutoBackupAndKeepLogin(in: outDir)
        testAutoRestoreWhenAccountListEmpty(in: outDir)
        testLaunchAntigravitySyncsBeforeOpen(in: outDir)
        testSanitizedEnvironmentStripsStaleProxy()

        print("ALL ANTIGRAVITY ACCOUNT TESTS PASSED")
    }

    static func testJSONAndCurrentParsing() {
        let sampleJSON = """
        [
          {
            "id": "acc-1",
            "email": "main@example.com",
            "name": "主号",
            "token": { "access_token": "secret", "refresh_token": "secret-refresh" },
            "quota": { "gemini_percentage": 88.5, "claude_percentage": 40.0 },
            "tags": ["primary"],
            "disabled": false,
            "banned": false,
            "validation_blocked": false,
            "last_used": 1700000001
          },
          {
            "id": "acc-2",
            "email": "work@example.com",
            "name": "",
            "disabled": false,
            "banned": false,
            "tags": [],
            "last_used": 1700000002
          }
        ]
        """
        let accounts = AntigravityAccountManager.parseAccountsJSON(sampleJSON)
        precondition(accounts.count == 2, "应解析出 2 个账号")
        precondition(accounts[0].displayName == "主号")
        precondition(accounts[1].displayName == "work", "空 name 应回退邮箱前缀")

        let sampleCurrent = """
        ╭───────────────────────────┬──────────────────┬──────────────────┬─────────────────────────────────────────────╮
        │ Target Host               ┆ Active Account   ┆ Running          ┆ Description                                 │
        ╞═══════════════════════════╪══════════════════╪══════════════════╪═════════════════════════════════════════════╡
        │ Antigravity App (Classic) ┆ main@example.com ┆ 🟢 Yes (v2.39.0) ┆ Official Desktop App (Target: app)          │
        │ Antigravity IDE           ┆ -                ┆ ⚪ No (v2.10.0)  ┆ VSCode-based IDE (Target: ide)              │
        │ Antigravity Plugin (ACP)  ┆ -                ┆ ⚪ No            ┆ IDE Plugin Daemon (Target: plugin)          │
        │ Antigravity CLI (agy)     ┆ main@example.com ┆ 🟢 Ready         ┆ Standalone Terminal CLI (Target: cli / agy) │
        ╰───────────────────────────┴──────────────────┴──────────────────┴─────────────────────────────────────────────╯
        """
        let hosts = AntigravityAccountManager.parseCurrentOutput(sampleCurrent)
        precondition(hosts[.app]?.activeEmail == "main@example.com")
        precondition(hosts[.app]?.isRunning == true)
        precondition(hosts[.ide]?.activeEmail == nil, "未登录宿主应解析为 nil")
        precondition(hosts[.cli]?.activeEmail == "main@example.com")
    }

    static func testPreferencesBackwardCompatibility() {
        let legacyJSON = #"{"reminderEnabled":true,"intervalMinutes":30}"#.data(using: .utf8)!
        let decoded = try! JSONDecoder().decode(Preferences.self, from: legacyJSON)
        precondition(decoded.intervalMinutes == 30)
        precondition(decoded.antigravityKeepLoginEnabled == true)
        precondition(decoded.antigravityAutoBackupCredentials == true)
        precondition(decoded.antigravityDisableAMBackground == true)
        precondition(decoded.antigravitySwitchTarget == "all")
    }

    @MainActor
    static func testRefreshAutoBackupAndKeepLogin(in dir: URL) {
        let runner = MockAntigravityCLIRunner()
        runner.accountsJSON = """
        [
          {"id":"acc-1","email":"main@example.com","name":"主号","disabled":false,"banned":false,"tags":[],"last_used":10},
          {"id":"acc-2","email":"work@example.com","name":"工作号","disabled":false,"banned":false,"tags":[],"last_used":20}
        ]
        """
        // 模拟 App 已掉登（Active Account 为 -），验证自动保活恢复
        runner.currentOutput = """
        │ Antigravity App (Classic) ┆ -                ┆ ⚪ No (v2.39.0)  ┆ Official Desktop App (Target: app)          │
        │ Antigravity IDE           ┆ main@example.com ┆ ⚪ No (v2.10.0)  ┆ VSCode-based IDE (Target: ide)              │
        │ Antigravity CLI (agy)     ┆ main@example.com ┆ 🟢 Ready         ┆ Standalone Terminal CLI (Target: cli / agy) │
        """
        let backupURL = dir.appendingPathComponent("backup-1.json")
        try? FileManager.default.removeItem(at: backupURL)

        let manager = AntigravityAccountManager(runner: runner, backupURL: backupURL)
        var prefs = Preferences()
        prefs.antigravityKeepLoginEnabled = true
        prefs.antigravityAutoBackupCredentials = true
        prefs.antigravityDisableAMBackground = true
        manager.configure(from: prefs, triggerRefresh: false)

        var done = false
        manager.refresh(silent: false, restoreIfEmpty: true, ensureKeepLogin: true) { ok in
            precondition(ok, "刷新应成功")
            done = true
        }
        pumpUntil { done && manager.hostStates[.app]?.activeEmail == "main@example.com" }

        // 检查本地备份文件存在且权限为 0600
        precondition(FileManager.default.fileExists(atPath: backupURL.path), "应自动生成本地凭证备份")
        let attrs = try! FileManager.default.attributesOfItem(atPath: backupURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        precondition((perms & 0o777) == 0o600, "凭证备份权限应为 0600，实际为 \(String(perms, radix: 8))")

        // 检查没有调用任何额度刷新命令（am refresh）且没有使用 --restart
        let calls = runner.recordedInvocations()
        precondition(!calls.contains(where: { $0.first == "refresh" }), "绝不能调用额度刷新命令")
        precondition(calls.contains(where: { $0.first == "config" && $0.contains("--quota-polling") && $0.contains("--tray") }),
                     "应关闭 AM 后台托盘与额度轮询")
        precondition(calls.contains(where: { $0.first == "switch" && !$0.contains("--restart") }),
                     "自动防掉登应调用不带 --restart 的热切换")

        // 验证手动切号到 acc-2
        var switched = false
        manager.switchAccount(manager.accounts[1]) { ok, _ in
            precondition(ok, "切换到工作号应成功")
            switched = true
        }
        pumpUntil { switched }
        precondition(manager.preferredAccountID == "acc-2")
        precondition(manager.hostStates[.app]?.activeEmail == "work@example.com")
    }

    @MainActor
    static func testAutoRestoreWhenAccountListEmpty(in dir: URL) {
        let runner = MockAntigravityCLIRunner()
        runner.accountsJSON = "[]"
        runner.importRestoresJSON = """
        [{"id":"acc-1","email":"main@example.com","name":"主号","disabled":false,"banned":false,"tags":[],"last_used":10}]
        """
        runner.currentOutput = """
        │ Antigravity App (Classic) ┆ main@example.com ┆ 🟢 Yes (v2.39.0) ┆ Official Desktop App (Target: app) │
        """
        let backupURL = dir.appendingPathComponent("backup-restore.json")
        try! "[]".write(to: backupURL, atomically: true, encoding: .utf8)

        let manager = AntigravityAccountManager(runner: runner, backupURL: backupURL)
        let prefs = Preferences()
        manager.configure(from: prefs, triggerRefresh: false)

        var done = false
        manager.refresh(silent: false, restoreIfEmpty: true, ensureKeepLogin: false) { ok in
            precondition(ok)
            done = true
        }
        pumpUntil { done }

        precondition(manager.accounts.count == 1 && manager.accounts[0].email == "main@example.com",
                     "账号列表为空时应从本地备份自动 import 恢复")
        precondition(runner.recordedInvocations().contains(where: { $0.first == "import" }))
    }

    @MainActor
    static func testLaunchAntigravitySyncsBeforeOpen(in dir: URL) {
        let runner = MockAntigravityCLIRunner()
        runner.accountsJSON = """
        [{"id":"acc-1","email":"main@example.com","name":"主号","disabled":false,"banned":false,"tags":[],"last_used":10}]
        """
        runner.currentOutput = """
        │ Antigravity App (Classic) ┆ main@example.com ┆ ⚪ No (v2.39.0)  ┆ Official Desktop App (Target: app) │
        """
        let backupURL = dir.appendingPathComponent("backup-launch.json")
        var launchedTargets: [AntigravitySwitchTarget] = []
        var switchHappenedBeforeLaunch = false

        let manager = AntigravityAccountManager(runner: runner, backupURL: backupURL) { target in
            switchHappenedBeforeLaunch = runner.recordedInvocations().contains(where: {
                $0.first == "switch" && $0.contains(target.rawValue)
            })
            launchedTargets.append(target)
            return true
        }
        manager.configure(from: Preferences(), triggerRefresh: false)

        var refreshed = false
        manager.refresh(silent: false, restoreIfEmpty: false, ensureKeepLogin: false) { ok in
            precondition(ok)
            refreshed = true
        }
        pumpUntil { refreshed }

        // 1. 正常联网：应先 switch 同步凭证，再启动 App
        var launchedApp = false
        manager.launchAntigravity(target: .app, showFeedback: false) { ok, _ in
            precondition(ok)
            launchedApp = true
        }
        pumpUntil { launchedApp }
        precondition(launchedTargets == [.app], "应拉起 Antigravity App")
        precondition(switchHappenedBeforeLaunch, "拉起应用前应先同步登录凭证")

        // 2. 离线/续签失败：仍应正常拉起 IDE，不阻塞启动
        runner.switchExitCode = 1
        var launchedIDE = false
        manager.launchAntigravity(target: .ide, showFeedback: false) { ok, _ in
            precondition(ok, "即使凭证续签失败，也应正常启动 IDE")
            launchedIDE = true
        }
        pumpUntil { launchedIDE }
        precondition(launchedTargets == [.app, .ide])
    }

    static func testSanitizedEnvironmentStripsStaleProxy() {
        let dirty: [String: String] = [
            "HOME": "/Users/test",
            "PATH": "/usr/bin:/bin",
            "HTTP_PROXY": "http://127.0.0.1:60258",
            "HTTPS_PROXY": "http://127.0.0.1:60258",
            "http_proxy": "http://127.0.0.1:60258",
            "https_proxy": "http://127.0.0.1:60258",
            "SSL_CERT_FILE": "/tmp/proxy_cert.pem",
            "NODE_EXTRA_CA_CERTS": "/tmp/proxy_cert.pem",
            "ANTIGRAVITY_CONVERSATION_ID": "abc"
        ]
        let clean = SystemAntigravityCLIRunner.sanitizedEnvironment(base: dirty, injectSystemProxy: false)
        precondition(clean["HOME"] == "/Users/test")
        precondition(clean["HTTP_PROXY"] == nil)
        precondition(clean["HTTPS_PROXY"] == nil)
        precondition(clean["http_proxy"] == nil)
        precondition(clean["https_proxy"] == nil)
        precondition(clean["SSL_CERT_FILE"] == nil)
        precondition(clean["NODE_EXTRA_CA_CERTS"] == nil)
        precondition(clean["ANTIGRAVITY_CONVERSATION_ID"] == nil)
    }

    @MainActor
    static func pumpUntil(timeout: TimeInterval = 5.0, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(condition(), "等待异步条件超时")
    }
}
