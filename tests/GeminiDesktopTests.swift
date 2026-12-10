import Cocoa
import Foundation

@main
struct GeminiDesktopTests {
    @MainActor
    static func main() {
        let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory(),
                         isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        testAccountConfigByteForByteRoundtrip()
        testPreferencesBackwardCompatibility()
        testSnapshotBackupAutoRestoreAndSwitch(in: outDir)
        testCreateNewSlotWithoutTouchingExisting(in: outDir)

        print("ALL GEMINI DESKTOP TESTS PASSED")
    }

    static func testAccountConfigByteForByteRoundtrip() {
        // 真实 macOS Gemini.app 生成的 29 字节 account_config（user1 激活，stored=[user1, user2]）
        let realHex = "2205757365723132090a057573657231100232090a0575736572321002"
        let raw = dataFromHex(realHex)
        let parsed = try! GeminiAccountConfig.parse(raw)
        precondition(parsed.active == "user1")
        precondition(parsed.stored.count == 2)
        precondition(parsed.stored[0].alias == "user1" && parsed.stored[0].context == 2)
        precondition(parsed.stored[1].alias == "user2" && parsed.stored[1].context == 2)

        let reencoded = parsed.encode()
        precondition(reencoded == raw, "account_config 编码必须与 Gemini.app 原生字节完全一致")

        var switched = parsed
        switched.select(alias: "user2")
        let reparsed = try! GeminiAccountConfig.parse(switched.encode())
        precondition(reparsed.active == "user2")
        precondition(reparsed.stored.count == 2)
    }

    static func testPreferencesBackwardCompatibility() {
        let legacy = #"{"reminderEnabled":true,"intervalMinutes":45}"#.data(using: .utf8)!
        let prefs = try! JSONDecoder().decode(Preferences.self, from: legacy)
        precondition(prefs.geminiKeepLoginEnabled == true)
        precondition(prefs.geminiAutoBackupSnapshots == true)
        precondition(prefs.geminiShowBubbleOnSwitch == true)
        precondition(prefs.geminiProfileLabels.isEmpty)
    }

    @MainActor
    static func testSnapshotBackupAutoRestoreAndSwitch(in dir: URL) {
        let fm = FileManager.default
        let root = dir.appendingPathComponent("mock-gemini-root", isDirectory: true)
        let snapDir = dir.appendingPathComponent("mock-gemini-snaps", isDirectory: true)
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: snapDir)

        let u1Dir = root.appendingPathComponent("Data/user1", isDirectory: true)
        let u2Dir = root.appendingPathComponent("Data/user2", isDirectory: true)
        try! fm.createDirectory(at: u1Dir, withIntermediateDirectories: true)
        try! fm.createDirectory(at: u2Dir, withIntermediateDirectories: true)

        let u1Auth = Data([0x2E, 0xBA, 0xFE, 0xCA]) + Data("user1-encrypted-auth-payload".utf8)
        let u2Auth = Data([0x2E, 0xBA, 0xFE, 0xCA]) + Data("user2-encrypted-auth-payload".utf8)
        try! u1Auth.write(to: u1Dir.appendingPathComponent("auth"))
        try! u2Auth.write(to: u2Dir.appendingPathComponent("auth"))

        let initialConfig = dataFromHex("2205757365723132090a057573657231100232090a0575736572321002")
        try! initialConfig.write(to: root.appendingPathComponent("account_config"))

        var running = true
        var terminatedCount = 0
        var launchedCount = 0

        let manager = GeminiDesktopAccountManager(
            rootURL: root,
            snapshotDirURL: snapDir,
            isAppRunningProvider: { running },
            terminateAppHandler: {
                terminatedCount += 1
                running = false
            },
            launchAppHandler: {
                launchedCount += 1
                running = true
                return true
            }
        )

        var prefs = Preferences()
        prefs.geminiProfileLabels = ["user1": "主号", "user2": "工作号"]
        manager.configure(from: prefs, triggerRefresh: false)
        manager.refresh(ensureKeepLogin: true)

        precondition(manager.profiles.count == 2)
        precondition(manager.activeAlias == "user1")
        precondition(manager.activeProfile?.displayName == "主号")
        precondition(manager.backedUpCount == 2)

        // 验证快照权限 0600
        let snap1Path = snapDir.appendingPathComponent("user1.auth").path
        let attrs = try! fm.attributesOfItem(atPath: snap1Path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        precondition((perms & 0o777) == 0o600, "快照权限应为 0600")

        // 模拟 user1 的 auth 和 account_config 被意外清空（掉登），验证自动从快照恢复
        try! fm.removeItem(at: u1Dir.appendingPathComponent("auth"))
        try! fm.removeItem(at: root.appendingPathComponent("account_config"))
        manager.refresh(ensureKeepLogin: true)
        precondition(try! Data(contentsOf: u1Dir.appendingPathComponent("auth")) == u1Auth, "应自动恢复 user1 auth")
        precondition(manager.activeAlias == "user1", "应自动恢复 account_config")

        // 切换到 user2 并启动：应先退出正在运行的 Gemini，再改写 account_config，再拉起 Gemini
        var switched = false
        manager.switchProfile(alias: "user2", launchAfter: true, showFeedback: false) { ok, _ in
            precondition(ok, "切换到 user2 应成功")
            switched = true
        }
        pumpUntil { switched }
        precondition(terminatedCount == 1, "切换前应优雅退出正在运行的 Gemini")
        precondition(launchedCount == 1, "切换后应重新拉起 Gemini")
        precondition(manager.activeAlias == "user2")
        let reread = try! GeminiAccountConfig.parse(try! Data(contentsOf: root.appendingPathComponent("account_config")))
        precondition(reread.active == "user2")
    }

    @MainActor
    static func testCreateNewSlotWithoutTouchingExisting(in dir: URL) {
        let fm = FileManager.default
        let root = dir.appendingPathComponent("mock-gemini-newslot", isDirectory: true)
        let snapDir = dir.appendingPathComponent("mock-gemini-newslot-snaps", isDirectory: true)
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: snapDir)

        let u1Dir = root.appendingPathComponent("Data/user1", isDirectory: true)
        let u2Dir = root.appendingPathComponent("Data/user2", isDirectory: true)
        try! fm.createDirectory(at: u1Dir, withIntermediateDirectories: true)
        try! fm.createDirectory(at: u2Dir, withIntermediateDirectories: true)
        let u1Auth = Data([0x2E, 0xBA, 0xFE, 0xCA]) + Data("u1-keep-intact".utf8)
        try! u1Auth.write(to: u1Dir.appendingPathComponent("auth"))
        try! dataFromHex("2205757365723132090a057573657231100232090a0575736572321002")
            .write(to: root.appendingPathComponent("account_config"))

        let manager = GeminiDesktopAccountManager(
            rootURL: root,
            snapshotDirURL: snapDir,
            isAppRunningProvider: { false },
            terminateAppHandler: {},
            launchAppHandler: { true }
        )
        manager.configure(from: Preferences(), triggerRefresh: false)

        var created = false
        manager.createNewSlotAndLaunch(showFeedback: false) { ok, _ in
            precondition(ok)
            created = true
        }
        pumpUntil { created }

        precondition(manager.activeAlias == "user3", "应自动开辟下一个空闲槽位 user3")
        precondition(fm.fileExists(atPath: root.appendingPathComponent("Data/user3").path))
        precondition(try! Data(contentsOf: u1Dir.appendingPathComponent("auth")) == u1Auth, "已有槽位凭证不得被改动")
    }

    static func dataFromHex(_ hex: String) -> Data {
        var bytes: [UInt8] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            bytes.append(UInt8(hex[idx..<next], radix: 16)!)
            idx = next
        }
        return Data(bytes)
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
