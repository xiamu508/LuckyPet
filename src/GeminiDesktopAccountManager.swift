import Cocoa
import Foundation

// MARK: - Gemini 桌面版 account_config Protobuf 编解码（与 com.google.GeminiMacOS 字节级兼容）

struct GeminiStoredAccount: Equatable, Sendable {
    var alias: String?
    var context: UInt64?
    var unknownRaw: Data = Data()
}

struct GeminiAccountConfig: Equatable, Sendable {
    var active: String?
    var stored: [GeminiStoredAccount] = []
    var unknownRaw: Data = Data()

    mutating func select(alias: String) {
        if !stored.contains(where: { $0.alias == alias }) {
            stored.append(GeminiStoredAccount(alias: alias, context: 2))
        }
        active = alias
    }

    static func parse(_ data: Data) throws -> GeminiAccountConfig {
        var config = GeminiAccountConfig()
        for field in try GeminiProtoWire.parseFields(data) {
            switch (field.number, field.wireType) {
            case (4, 2):
                guard let s = String(data: field.value, encoding: .utf8) else {
                    throw GeminiProtoError.invalidUTF8
                }
                config.active = s
            case (6, 2):
                let entry = try parseStoredAccount(field.value)
                config.stored.append(entry)
            default:
                config.unknownRaw.append(field.raw)
            }
        }
        return config
    }

    private static func parseStoredAccount(_ data: Data) throws -> GeminiStoredAccount {
        var entry = GeminiStoredAccount()
        for field in try GeminiProtoWire.parseFields(data) {
            switch (field.number, field.wireType) {
            case (1, 2):
                guard let s = String(data: field.value, encoding: .utf8) else {
                    throw GeminiProtoError.invalidUTF8
                }
                entry.alias = s
            case (2, 0):
                let (v, _) = try GeminiProtoWire.readVarint(field.value, offset: 0)
                entry.context = v
            default:
                entry.unknownRaw.append(field.raw)
            }
        }
        return entry
    }

    func encode() -> Data {
        var out = unknownRaw
        if let active {
            out.append(GeminiProtoWire.encodeLengthDelimited(fieldNumber: 4, payload: Data(active.utf8)))
        }
        for entry in stored {
            var nested = entry.unknownRaw
            if let alias = entry.alias {
                nested.append(GeminiProtoWire.encodeLengthDelimited(fieldNumber: 1, payload: Data(alias.utf8)))
            }
            if let context = entry.context {
                nested.append(GeminiProtoWire.encodeVarintField(fieldNumber: 2, value: context))
            }
            out.append(GeminiProtoWire.encodeLengthDelimited(fieldNumber: 6, payload: nested))
        }
        return out
    }
}

enum GeminiProtoError: Error, LocalizedError {
    case truncated
    case invalidTag
    case invalidWireType
    case invalidUTF8

    var errorDescription: String? {
        switch self {
        case .truncated: return "account_config 数据不完整"
        case .invalidTag: return "account_config 字段标签无效"
        case .invalidWireType: return "account_config 编码类型无效"
        case .invalidUTF8: return "account_config 字符串编码无效"
        }
    }
}

private enum GeminiProtoWire {
    struct Field {
        let number: UInt32
        let wireType: UInt8
        let raw: Data
        let value: Data
    }

    static func parseFields(_ data: Data) throws -> [Field] {
        var fields: [Field] = []
        var offset = 0
        while offset < data.count {
            let start = offset
            let (tag, afterTag) = try readVarint(data, offset: offset)
            let number64 = tag >> 3
            guard number64 > 0, number64 <= 0x1FFF_FFFF else { throw GeminiProtoError.invalidTag }
            let number = UInt32(number64)
            let wireType = UInt8(tag & 0x07)

            let valueStart: Int
            let valueEnd: Int
            switch wireType {
            case 0: // varint
                valueStart = afterTag
                let (_, end) = try readVarint(data, offset: afterTag)
                valueEnd = end
            case 1: // 64-bit
                valueStart = afterTag
                valueEnd = afterTag + 8
                guard valueEnd <= data.count else { throw GeminiProtoError.truncated }
            case 2: // length-delimited
                let (len64, payloadStart) = try readVarint(data, offset: afterTag)
                guard len64 <= UInt64(data.count - payloadStart) else { throw GeminiProtoError.truncated }
                valueStart = payloadStart
                valueEnd = payloadStart + Int(len64)
            case 5: // 32-bit
                valueStart = afterTag
                valueEnd = afterTag + 4
                guard valueEnd <= data.count else { throw GeminiProtoError.truncated }
            default:
                throw GeminiProtoError.invalidWireType
            }

            let raw = data.subdata(in: start..<valueEnd)
            let value = data.subdata(in: valueStart..<valueEnd)
            fields.append(Field(number: number, wireType: wireType, raw: raw, value: value))
            offset = valueEnd
        }
        return fields
    }

    static func readVarint(_ data: Data, offset: Int) throws -> (UInt64, Int) {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var idx = offset
        while idx < data.count {
            let byte = data[idx]
            idx += 1
            if shift >= 64 { throw GeminiProtoError.invalidTag }
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return (result, idx)
            }
            shift += 7
        }
        throw GeminiProtoError.truncated
    }

    static func encodeVarint(_ value: UInt64) -> Data {
        var v = value
        var out = Data()
        while true {
            if (v & ~0x7F) == 0 {
                out.append(UInt8(v))
                return out
            }
            out.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
    }

    static func encodeVarintField(fieldNumber: UInt32, value: UInt64) -> Data {
        var out = encodeVarint((UInt64(fieldNumber) << 3) | 0)
        out.append(encodeVarint(value))
        return out
    }

    static func encodeLengthDelimited(fieldNumber: UInt32, payload: Data) -> Data {
        var out = encodeVarint((UInt64(fieldNumber) << 3) | 2)
        out.append(encodeVarint(UInt64(payload.count)))
        out.append(payload)
        return out
    }
}

// MARK: - Gemini 桌面版账号槽位模型

struct GeminiDesktopProfile: Identifiable, Equatable, Sendable {
    var id: String { alias }
    let alias: String
    let customLabel: String?
    let hasLiveAuth: Bool
    let hasSnapshotBackup: Bool
    let liveAuthModifiedAt: Date?
    let snapshotModifiedAt: Date?

    var displayName: String {
        if let customLabel, !customLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customLabel
        }
        if alias.hasPrefix("user"), let num = Int(alias.dropFirst(4)) {
            return "账号槽位 \(num)"
        }
        return alias
    }

    var statusSummary: String {
        if hasLiveAuth && hasSnapshotBackup { return "\(alias) · 凭证已备份" }
        if hasLiveAuth { return "\(alias) · 凭证有效" }
        if hasSnapshotBackup { return "\(alias) · 可从快照恢复" }
        return "\(alias) · 待在 Gemini 内登录"
    }

    var hasAnyValidAuth: Bool { hasLiveAuth || hasSnapshotBackup }
}

/// macOS 原生 Gemini 桌面版（`com.google.GeminiMacOS`）极简槽位切换与防掉登管理器：
/// - 零钥匙串访问、零外部 CLI、零后台驻留、零额度查询；
/// - 通过原子读写 `account_config` 与按槽位（`user1`/`user2`...）以 `0600` 权限保留 `auth` 快照实现切号与防掉登。
@MainActor
final class GeminiDesktopAccountManager {

    nonisolated static let geminiBundleID = "com.google.GeminiMacOS"
    nonisolated static let authContainerMagic: [UInt8] = [0x2E, 0xBA, 0xFE, 0xCA] // 0xCAFEBA2E little-endian

    private let rootURL: URL
    private let snapshotDirURL: URL
    private let workerQueue = DispatchQueue(label: "com.jiean.luckypet.gemini.desktop", qos: .userInitiated)
    private let isAppRunningProvider: @MainActor () -> Bool
    private let terminateAppHandler: @MainActor () -> Void
    private let launchAppHandler: @MainActor () -> Bool

    private(set) var profiles: [GeminiDesktopProfile] = []
    private(set) var activeAlias: String?
    private(set) var preferredAlias: String?
    private(set) var profileLabels: [String: String] = [:]
    private(set) var keepLoginEnabled: Bool = true
    private(set) var autoBackupEnabled: Bool = true

    private(set) var isBusy: Bool = false
    private(set) var busyMessage: String?
    private(set) var lastStatusMessage: String?
    private(set) var lastErrorMessage: String?
    private(set) var lastBackupDate: Date?

    private var observers: [NSObjectProtocol] = []
    private var observersInstalled = false
    private var lastAutoEnsureAt: Date?

    var onChange: (() -> Void)?
    var onPreferredAliasAdopted: ((String) -> Void)?
    var onActionFeedback: ((String, Bool) -> Void)?

    init(rootURL: URL? = nil,
         snapshotDirURL: URL? = nil,
         isAppRunningProvider: (@MainActor () -> Bool)? = nil,
         terminateAppHandler: (@MainActor () -> Void)? = nil,
         launchAppHandler: (@MainActor () -> Bool)? = nil) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.rootURL = rootURL ?? appSupport.appendingPathComponent("com.google.GeminiMacOS", isDirectory: true)
        self.snapshotDirURL = snapshotDirURL ?? Preferences.storePath
            .deletingLastPathComponent()
            .appendingPathComponent("gemini_snapshots", isDirectory: true)
        self.isAppRunningProvider = isAppRunningProvider ?? { Self.detectGeminiRunning() }
        self.terminateAppHandler = terminateAppHandler ?? { Self.terminateRunningGemini() }
        self.launchAppHandler = launchAppHandler ?? { Self.openGeminiApp() }
    }

    var isGeminiAppInstalled: Bool {
        Self.resolveGeminiAppURL() != nil
    }

    var isGeminiDataPresent: Bool {
        FileManager.default.fileExists(atPath: rootURL.path)
    }

    var activeProfile: GeminiDesktopProfile? {
        if let activeAlias, let match = profiles.first(where: { $0.alias == activeAlias }) {
            return match
        }
        if let preferredAlias, let match = profiles.first(where: { $0.alias == preferredAlias }) {
            return match
        }
        return profiles.first(where: { $0.hasAnyValidAuth }) ?? profiles.first
    }

    var needsCredentialRestore: Bool {
        guard let active = activeProfile else { return false }
        return !active.hasLiveAuth && active.hasSnapshotBackup
    }

    var backedUpCount: Int {
        profiles.filter(\.hasSnapshotBackup).count
    }

    // MARK: - 配置与生命周期

    func configure(from prefs: Preferences, triggerRefresh: Bool = false) {
        keepLoginEnabled = prefs.geminiKeepLoginEnabled
        autoBackupEnabled = prefs.geminiAutoBackupSnapshots
        preferredAlias = prefs.geminiPreferredAlias
        profileLabels = prefs.geminiProfileLabels

        installWorkspaceObserversIfNeeded()
        // 仅改标签时立即重算列表显示名
        if !profiles.isEmpty {
            profiles = profiles.map { p in
                GeminiDesktopProfile(
                    alias: p.alias,
                    customLabel: profileLabels[p.alias],
                    hasLiveAuth: p.hasLiveAuth,
                    hasSnapshotBackup: p.hasSnapshotBackup,
                    liveAuthModifiedAt: p.liveAuthModifiedAt,
                    snapshotModifiedAt: p.snapshotModifiedAt
                )
            }
        }
        onChange?()

        if triggerRefresh {
            refresh(ensureKeepLogin: keepLoginEnabled)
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
            guard bundleID == GeminiDesktopAccountManager.geminiBundleID || appName == "Gemini" else { return }
            Task { @MainActor [weak self] in
                self?.handleGeminiLaunched()
            }
        }

        let terminateHandler: @Sendable (Notification) -> Void = { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let bundleID = app.bundleIdentifier ?? ""
            let appName = app.localizedName ?? ""
            guard bundleID == GeminiDesktopAccountManager.geminiBundleID || appName == "Gemini" else { return }
            Task { @MainActor [weak self] in
                // Gemini 退出后立刻同步最新 auth 快照（捕获刚登录的新号或刷新后的 token）
                self?.refresh(ensureKeepLogin: false)
            }
        }

        observers.append(nc.addObserver(forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: nil, using: launchHandler))
        observers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil, using: launchHandler))
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil, using: terminateHandler))
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh(ensureKeepLogin: self?.keepLoginEnabled ?? true)
            }
        })
    }

    private func handleGeminiLaunched() {
        guard keepLoginEnabled else { return }
        let now = Date()
        if let last = lastAutoEnsureAt, now.timeIntervalSince(last) < 15 { return }
        lastAutoEnsureAt = now
        refresh(ensureKeepLogin: true)
    }

    // MARK: - 核心操作：扫描 / 备份 / 防掉登恢复 / 切号 / 新槽位 / 启动

    func refresh(ensureKeepLogin: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let root = rootURL
        let snapDir = snapshotDirURL
        let labels = profileLabels
        let autoBackup = autoBackupEnabled
        let remembered = preferredAlias

        let scanResult = Self.scanAndMaintain(
            rootURL: root,
            snapshotDirURL: snapDir,
            labels: labels,
            autoBackup: autoBackup,
            restoreMissingForAlias: ensureKeepLogin ? remembered : nil
        )

        profiles = scanResult.profiles
        activeAlias = scanResult.activeAlias
        lastBackupDate = scanResult.latestSnapshotDate
        lastErrorMessage = scanResult.errorMessage
        if let info = scanResult.statusMessage {
            lastStatusMessage = info
        }
        if preferredAlias == nil, let adopted = activeAlias ?? profiles.first(where: \.hasAnyValidAuth)?.alias {
            preferredAlias = adopted
            onPreferredAliasAdopted?(adopted)
        }
        onChange?()
        if scanResult.didAutoRestore, let info = scanResult.statusMessage {
            onActionFeedback?(info, true)
        }
        completion?(scanResult.errorMessage == nil)
    }

    /// 切换到指定槽位（若 Gemini 正在运行会先优雅退出，再原子更新 `account_config` 并按需恢复 `auth` 快照，随后拉起 Gemini）。
    func switchProfile(alias: String,
                       launchAfter: Bool = true,
                       showFeedback: Bool = true,
                       completion: ((Bool, String) -> Void)? = nil) {
        guard Self.isValidAlias(alias) else {
            let msg = "无效的 Gemini 槽位名称：\(alias)"
            lastErrorMessage = msg
            onChange?()
            completion?(false, msg)
            return
        }
        guard !isBusy else {
            completion?(false, "正在执行其他 Gemini 账号操作，请稍候")
            return
        }

        let displayName = profiles.first(where: { $0.alias == alias })?.displayName ?? alias
        isBusy = true
        busyMessage = "正在切换到 \(displayName)…"
        lastErrorMessage = nil
        onChange?()

        // 1. 先备份当前所有有效槽位快照，防止切换前丢失最新登录态
        if autoBackupEnabled {
            _ = Self.scanAndMaintain(
                rootURL: rootURL,
                snapshotDirURL: snapshotDirURL,
                labels: profileLabels,
                autoBackup: true,
                restoreMissingForAlias: nil
            )
        }

        // 2. 若 Gemini 正在运行，先优雅退出，避免其退出时回写旧的 account_config
        let wasRunning = isAppRunningProvider()
        if wasRunning {
            terminateAppHandler()
        }

        waitForGeminiExit(maxWait: wasRunning ? 3.5 : 0.0) { [weak self] exited in
            guard let self else { return }
            guard exited else {
                self.isBusy = false
                self.busyMessage = nil
                let msg = "Gemini 仍在运行且未能自动退出，请先手动退出 Gemini 后再切换"
                self.lastErrorMessage = msg
                self.onChange?()
                if showFeedback { self.onActionFeedback?(msg, false) }
                completion?(false, msg)
                return
            }

            let root = self.rootURL
            let snapDir = self.snapshotDirURL
            let labels = self.profileLabels
            let autoBackup = self.autoBackupEnabled

            self.workerQueue.async { [weak self] in
                let applyResult = Self.applySwitchOnDisk(
                    alias: alias,
                    rootURL: root,
                    snapshotDirURL: snapDir,
                    createIfMissing: false
                )
                let scan = Self.scanAndMaintain(
                    rootURL: root,
                    snapshotDirURL: snapDir,
                    labels: labels,
                    autoBackup: autoBackup,
                    restoreMissingForAlias: nil
                )

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isBusy = false
                    self.busyMessage = nil
                    self.profiles = scan.profiles
                    self.activeAlias = scan.activeAlias
                    self.lastBackupDate = scan.latestSnapshotDate

                    switch applyResult {
                    case .success(let restoredSnapshot):
                        self.preferredAlias = alias
                        self.onPreferredAliasAdopted?(alias)
                        self.lastAutoEnsureAt = Date()
                        var launched = true
                        if launchAfter {
                            launched = self.launchAppHandler()
                        }
                        let suffix = restoredSnapshot ? "（已从快照恢复凭证）" : ""
                        let msg: String
                        if launchAfter && !launched {
                            msg = "已切换到 \(displayName)，但未找到 Gemini.app"
                            self.lastErrorMessage = msg
                        } else {
                            msg = launchAfter
                                ? "已切换到 Gemini · \(displayName) 并启动\(suffix)"
                                : "已切换到 Gemini · \(displayName)\(suffix)"
                            self.lastStatusMessage = msg
                            self.lastErrorMessage = nil
                        }
                        self.onChange?()
                        if showFeedback { self.onActionFeedback?(msg, !launchAfter || launched) }
                        completion?(!launchAfter || launched, msg)

                    case .failure(let error):
                        let msg = "切换失败：\(error.localizedDescription)"
                        self.lastErrorMessage = msg
                        self.onChange?()
                        if showFeedback { self.onActionFeedback?(msg, false) }
                        completion?(false, msg)
                    }
                }
            }
        }
    }

    /// 校验当前槽位凭证（缺失时自动从本地 `0600` 快照恢复）并启动 Gemini.app。
    func launchGemini(showFeedback: Bool = true, completion: ((Bool, String) -> Void)? = nil) {
        if keepLoginEnabled {
            refresh(ensureKeepLogin: true)
        }
        let targetName = activeProfile?.displayName ?? activeAlias ?? "Gemini"
        lastAutoEnsureAt = Date()
        let launched = launchAppHandler()
        let msg = launched ? "已启动 Gemini（\(targetName)）" : "未找到 Gemini.app，请确认已安装"
        if launched {
            lastStatusMessage = msg
            lastErrorMessage = nil
        } else {
            lastErrorMessage = msg
        }
        onChange?()
        if showFeedback { onActionFeedback?(msg, launched) }
        completion?(launched, msg)
    }

    /// 手动把全部已登录槽位的 `auth` 与 `account_config` 立即备份到 LuckyPet 本地快照目录（0600）。
    func backupAllSnapshotsNow(completion: ((Bool, String) -> Void)? = nil) {
        let scan = Self.scanAndMaintain(
            rootURL: rootURL,
            snapshotDirURL: snapshotDirURL,
            labels: profileLabels,
            autoBackup: true,
            restoreMissingForAlias: nil
        )
        profiles = scan.profiles
        activeAlias = scan.activeAlias
        lastBackupDate = scan.latestSnapshotDate
        let count = profiles.filter(\.hasSnapshotBackup).count
        let msg = count > 0 ? "已在 LuckyPet 本地保留 \(count) 个 Gemini 槽位凭证快照" : "暂未发现有效的 Gemini 登录凭证"
        lastStatusMessage = msg
        lastErrorMessage = scan.errorMessage
        onChange?()
        completion?(count > 0, msg)
    }

    /// 强制用本地快照恢复当前槽位的 `auth` 与 `account_config`（防掉登救急）。
    func restoreActiveSnapshotNow(launchAfter: Bool = false,
                                  showFeedback: Bool = true,
                                  completion: ((Bool, String) -> Void)? = nil) {
        guard let alias = activeProfile?.alias ?? preferredAlias ?? activeAlias else {
            let msg = "暂无可恢复的 Gemini 账号槽位"
            lastErrorMessage = msg
            onChange?()
            completion?(false, msg)
            return
        }
        let wasRunning = isAppRunningProvider()
        if wasRunning { terminateAppHandler() }

        waitForGeminiExit(maxWait: wasRunning ? 3.5 : 0.0) { [weak self] exited in
            guard let self else { return }
            guard exited else {
                let msg = "请先退出正在运行的 Gemini，再恢复凭证快照"
                self.lastErrorMessage = msg
                self.onChange?()
                completion?(false, msg)
                return
            }
            let result = Self.forceRestoreSnapshotOnDisk(
                alias: alias,
                rootURL: self.rootURL,
                snapshotDirURL: self.snapshotDirURL
            )
            self.refresh(ensureKeepLogin: false)
            switch result {
            case .success:
                var launched = true
                if launchAfter { launched = self.launchAppHandler() }
                let name = self.profiles.first(where: { $0.alias == alias })?.displayName ?? alias
                let msg = "已从本地快照恢复 Gemini · \(name) 的登录凭证"
                self.lastStatusMessage = msg
                self.lastErrorMessage = nil
                self.onChange?()
                if showFeedback { self.onActionFeedback?(msg, launched) }
                completion?(launched, msg)
            case .failure(let err):
                let msg = "恢复快照失败：\(err.localizedDescription)"
                self.lastErrorMessage = msg
                self.onChange?()
                if showFeedback { self.onActionFeedback?(msg, false) }
                completion?(false, msg)
            }
        }
    }

    /// 开辟一个新的隔离槽位（如 `user3`），切换到该空槽位并启动 `Gemini.app` 供用户直接登录新 Google 账号，
    /// 原有 `user1`/`user2` 凭证完全不受影响。
    func createNewSlotAndLaunch(showFeedback: Bool = true, completion: ((Bool, String) -> Void)? = nil) {
        guard !isBusy else {
            completion?(false, "正在执行其他操作，请稍候")
            return
        }
        refresh(ensureKeepLogin: false)
        let used = Set(profiles.map(\.alias))
        let nextAlias = Self.nextFreeAlias(excluding: used)

        isBusy = true
        busyMessage = "正在准备新槽位 \(nextAlias)…"
        lastErrorMessage = nil
        onChange?()

        let wasRunning = isAppRunningProvider()
        if wasRunning { terminateAppHandler() }

        waitForGeminiExit(maxWait: wasRunning ? 3.5 : 0.0) { [weak self] exited in
            guard let self else { return }
            guard exited else {
                self.isBusy = false
                self.busyMessage = nil
                let msg = "Gemini 仍在运行，请先退出后再新增槽位"
                self.lastErrorMessage = msg
                self.onChange?()
                completion?(false, msg)
                return
            }

            let root = self.rootURL
            let snapDir = self.snapshotDirURL
            let labels = self.profileLabels
            let autoBackup = self.autoBackupEnabled

            self.workerQueue.async { [weak self] in
                let applyResult = Self.applySwitchOnDisk(
                    alias: nextAlias,
                    rootURL: root,
                    snapshotDirURL: snapDir,
                    createIfMissing: true
                )
                let scan = Self.scanAndMaintain(
                    rootURL: root,
                    snapshotDirURL: snapDir,
                    labels: labels,
                    autoBackup: autoBackup,
                    restoreMissingForAlias: nil
                )
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isBusy = false
                    self.busyMessage = nil
                    self.profiles = scan.profiles
                    self.activeAlias = scan.activeAlias
                    switch applyResult {
                    case .success:
                        self.preferredAlias = nextAlias
                        self.onPreferredAliasAdopted?(nextAlias)
                        let launched = self.launchAppHandler()
                        let msg = launched
                            ? "已创建新槽位 \(nextAlias) 并启动 Gemini，请在窗口内登录新账号"
                            : "已创建新槽位 \(nextAlias)，请手动打开 Gemini 登录"
                        self.lastStatusMessage = msg
                        self.lastErrorMessage = nil
                        self.onChange?()
                        if showFeedback { self.onActionFeedback?(msg, launched) }
                        completion?(launched, msg)
                    case .failure(let err):
                        let msg = "新增槽位失败：\(err.localizedDescription)"
                        self.lastErrorMessage = msg
                        self.onChange?()
                        completion?(false, msg)
                    }
                }
            }
        }
    }

    // MARK: - 内部等待与磁盘原子操作

    private func waitForGeminiExit(maxWait: TimeInterval, completion: @escaping @MainActor (Bool) -> Void) {
        guard maxWait > 0, isAppRunningProvider() else {
            completion(true)
            return
        }
        let deadline = Date().addingTimeInterval(maxWait)
        func poll() {
            if !self.isAppRunningProvider() {
                completion(true)
                return
            }
            if Date() >= deadline {
                completion(false)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                poll()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            poll()
        }
    }

    private struct ScanOutcome {
        let profiles: [GeminiDesktopProfile]
        let activeAlias: String?
        let latestSnapshotDate: Date?
        let didAutoRestore: Bool
        let statusMessage: String?
        let errorMessage: String?
    }

    nonisolated static func isValidAuthContainer(_ data: Data) -> Bool {
        guard data.count >= 16 else { return false }
        return Array(data.prefix(4)) == authContainerMagic
    }

    nonisolated static func isValidAlias(_ alias: String) -> Bool {
        guard alias.hasPrefix("user"), alias.count > 4 else { return false }
        return alias.dropFirst(4).allSatisfy(\.isNumber)
    }

    nonisolated static func nextFreeAlias(excluding used: Set<String>) -> String {
        var n = 1
        while used.contains("user\(n)") { n += 1 }
        return "user\(n)"
    }

    nonisolated private static func scanAndMaintain(rootURL: URL,
                                                    snapshotDirURL: URL,
                                                    labels: [String: String],
                                                    autoBackup: Bool,
                                                    restoreMissingForAlias: String?) -> ScanOutcome {
        let fm = FileManager.default
        let configURL = rootURL.appendingPathComponent("account_config")
        let dataDirURL = rootURL.appendingPathComponent("Data", isDirectory: true)
        var didAutoRestore = false
        var statusMsg: String?

        var config = GeminiAccountConfig()
        if let rawConfig = try? Data(contentsOf: configURL),
           let parsed = try? GeminiAccountConfig.parse(rawConfig) {
            config = parsed
        } else if let target = restoreMissingForAlias,
                  fm.fileExists(atPath: snapshotAuthURL(in: snapshotDirURL, alias: target).path) {
            // 若 account_config 丢失但本地快照还在，自动重建 account_config
            config.select(alias: target)
            try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
            try? config.encode().write(to: configURL, options: .atomic)
            didAutoRestore = true
            statusMsg = "已自动恢复 Gemini 账号配置（\(labels[target] ?? target)）"
        }

        // 收集所有已知槽位（来自 account_config、Data/user* 目录以及本地快照目录）
        var aliasSet = Set<String>()
        if let active = config.active, isValidAlias(active) { aliasSet.insert(active) }
        for entry in config.stored {
            if let a = entry.alias, isValidAlias(a) { aliasSet.insert(a) }
        }
        if let items = try? fm.contentsOfDirectory(atPath: dataDirURL.path) {
            for item in items where isValidAlias(item) { aliasSet.insert(item) }
        }
        if let snaps = try? fm.contentsOfDirectory(atPath: snapshotDirURL.path) {
            for file in snaps where file.hasSuffix(".auth") {
                let alias = String(file.dropLast(5))
                if isValidAlias(alias) { aliasSet.insert(alias) }
            }
        }

        let sortedAliases = aliasSet.sorted { lhs, rhs in
            let lNum = Int(lhs.dropFirst(4)) ?? Int.max
            let rNum = Int(rhs.dropFirst(4)) ?? Int.max
            return lNum != rNum ? lNum < rNum : lhs < rhs
        }

        if autoBackup {
            ensureSecureDir(snapshotDirURL)
            if let rawConfig = try? Data(contentsOf: configURL), !rawConfig.isEmpty {
                let bakURL = snapshotDirURL.appendingPathComponent("account_config.bak")
                if (try? Data(contentsOf: bakURL)) != rawConfig {
                    try? rawConfig.write(to: bakURL, options: .atomic)
                    restrictFilePermissions(bakURL.path)
                }
            }
        }

        var profiles: [GeminiDesktopProfile] = []
        var latestSnap: Date?

        for alias in sortedAliases {
            let liveAuthURL = dataDirURL.appendingPathComponent(alias, isDirectory: true).appendingPathComponent("auth")
            let snapURL = snapshotAuthURL(in: snapshotDirURL, alias: alias)

            var liveData = try? Data(contentsOf: liveAuthURL)
            var liveValid = liveData.map(isValidAuthContainer) ?? false

            let snapData = try? Data(contentsOf: snapURL)
            var snapValid = snapData.map(isValidAuthContainer) ?? false

            // 自动防掉登：目标槽位 live auth 丢失或损坏时，从本地 0600 快照自动恢复
            if !liveValid, snapValid, let snapData,
               let target = restoreMissingForAlias,
               (alias == target || alias == config.active) {
                let slotDir = dataDirURL.appendingPathComponent(alias, isDirectory: true)
                try? fm.createDirectory(at: slotDir, withIntermediateDirectories: true)
                if (try? snapData.write(to: liveAuthURL, options: .atomic)) != nil {
                    restrictFilePermissions(liveAuthURL.path)
                    liveData = snapData
                    liveValid = true
                    didAutoRestore = true
                    statusMsg = "已自动恢复 Gemini · \(labels[alias] ?? alias) 的登录凭证"
                }
            }

            // 自动备份：把有效的 live auth 同步写入 0600 快照
            if autoBackup, liveValid, let liveData {
                ensureSecureDir(snapshotDirURL)
                if snapData != liveData {
                    if (try? liveData.write(to: snapURL, options: .atomic)) != nil {
                        restrictFilePermissions(snapURL.path)
                        snapValid = true
                    }
                }
            }

            let liveMod = (try? fm.attributesOfItem(atPath: liveAuthURL.path))?[.modificationDate] as? Date
            let snapMod = (try? fm.attributesOfItem(atPath: snapURL.path))?[.modificationDate] as? Date
            if let snapMod, latestSnap == nil || snapMod > latestSnap! {
                latestSnap = snapMod
            }

            profiles.append(GeminiDesktopProfile(
                alias: alias,
                customLabel: labels[alias],
                hasLiveAuth: liveValid,
                hasSnapshotBackup: snapValid,
                liveAuthModifiedAt: liveMod,
                snapshotModifiedAt: snapMod
            ))
        }

        return ScanOutcome(
            profiles: profiles,
            activeAlias: config.active,
            latestSnapshotDate: latestSnap,
            didAutoRestore: didAutoRestore,
            statusMessage: statusMsg,
            errorMessage: nil
        )
    }

    nonisolated private static func applySwitchOnDisk(alias: String,
                                                      rootURL: URL,
                                                      snapshotDirURL: URL,
                                                      createIfMissing: Bool) -> Result<Bool, Error> {
        let fm = FileManager.default
        let configURL = rootURL.appendingPathComponent("account_config")
        let dataDirURL = rootURL.appendingPathComponent("Data", isDirectory: true)
        let slotDirURL = dataDirURL.appendingPathComponent(alias, isDirectory: true)
        let liveAuthURL = slotDirURL.appendingPathComponent("auth")
        let snapURL = snapshotAuthURL(in: snapshotDirURL, alias: alias)

        do {
            try fm.createDirectory(at: dataDirURL, withIntermediateDirectories: true)
            var restoredSnapshot = false

            let liveValid = (try? Data(contentsOf: liveAuthURL)).map(isValidAuthContainer) ?? false
            if !liveValid {
                if let snapData = try? Data(contentsOf: snapURL), isValidAuthContainer(snapData) {
                    try fm.createDirectory(at: slotDirURL, withIntermediateDirectories: true)
                    try? fm.setAttributes([.posixPermissions: 0o750], ofItemAtPath: slotDirURL.path)
                    try snapData.write(to: liveAuthURL, options: .atomic)
                    restrictFilePermissions(liveAuthURL.path)
                    restoredSnapshot = true
                } else if createIfMissing {
                    try fm.createDirectory(at: slotDirURL, withIntermediateDirectories: true)
                    try? fm.setAttributes([.posixPermissions: 0o750], ofItemAtPath: slotDirURL.path)
                } else if !fm.fileExists(atPath: slotDirURL.path) {
                    return .failure(NSError(domain: "LuckyPet.Gemini", code: 1,
                                            userInfo: [NSLocalizedDescriptionKey: "槽位 \(alias) 不存在且无可用快照"]))
                }
            }

            var config = GeminiAccountConfig()
            if let rawConfig = try? Data(contentsOf: configURL), !rawConfig.isEmpty {
                config = try GeminiAccountConfig.parse(rawConfig)
            }
            config.select(alias: alias)
            let encoded = config.encode()
            try encoded.write(to: configURL, options: .atomic)

            // 写后回读校验
            let reread = try GeminiAccountConfig.parse(try Data(contentsOf: configURL))
            guard reread.active == alias else {
                return .failure(NSError(domain: "LuckyPet.Gemini", code: 2,
                                        userInfo: [NSLocalizedDescriptionKey: "写入 account_config 后校验不一致"]))
            }
            return .success(restoredSnapshot)
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func forceRestoreSnapshotOnDisk(alias: String,
                                                               rootURL: URL,
                                                               snapshotDirURL: URL) -> Result<Void, Error> {
        let fm = FileManager.default
        let snapURL = snapshotAuthURL(in: snapshotDirURL, alias: alias)
        guard let snapData = try? Data(contentsOf: snapURL), isValidAuthContainer(snapData) else {
            return .failure(NSError(domain: "LuckyPet.Gemini", code: 3,
                                    userInfo: [NSLocalizedDescriptionKey: "未找到 \(alias) 的有效本地快照"]))
        }
        let slotDirURL = rootURL
            .appendingPathComponent("Data", isDirectory: true)
            .appendingPathComponent(alias, isDirectory: true)
        let liveAuthURL = slotDirURL.appendingPathComponent("auth")
        let configURL = rootURL.appendingPathComponent("account_config")

        do {
            try fm.createDirectory(at: slotDirURL, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o750], ofItemAtPath: slotDirURL.path)
            try snapData.write(to: liveAuthURL, options: .atomic)
            restrictFilePermissions(liveAuthURL.path)

            var config = GeminiAccountConfig()
            if let rawConfig = try? Data(contentsOf: configURL), !rawConfig.isEmpty,
               let parsed = try? GeminiAccountConfig.parse(rawConfig) {
                config = parsed
            }
            config.select(alias: alias)
            try config.encode().write(to: configURL, options: .atomic)
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func snapshotAuthURL(in dir: URL, alias: String) -> URL {
        dir.appendingPathComponent("\(alias).auth")
    }

    nonisolated private static func ensureSecureDir(_ dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }

    nonisolated private static func restrictFilePermissions(_ path: String) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    // MARK: - 进程检测与干净启动

    static func resolveGeminiAppURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: geminiBundleID) {
            return url
        }
        let fallback = "/Applications/Gemini.app"
        if FileManager.default.fileExists(atPath: fallback) {
            return URL(fileURLWithPath: fallback)
        }
        return nil
    }

    static func detectGeminiRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            !app.isTerminated && (app.bundleIdentifier == geminiBundleID || app.localizedName == "Gemini")
        }
    }

    static func terminateRunningGemini() {
        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated else { continue }
            if app.bundleIdentifier == geminiBundleID || app.localizedName == "Gemini" {
                app.terminate()
            }
        }
    }

    private static func openGeminiApp() -> Bool {
        guard let appURL = resolveGeminiAppURL() else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", appURL.path]
        process.environment = SystemAntigravityCLIRunner.sanitizedEnvironment(injectSystemProxy: true)
        do {
            try process.run()
            return true
        } catch {
            NSLog("[Gemini] 启动 Gemini.app 失败: %@", error.localizedDescription)
            return false
        }
    }
}
