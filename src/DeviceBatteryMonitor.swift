import Cocoa

@MainActor
protocol BluetoothBatteryProviding: AnyObject {
    var devices: [String: BatteryDevice] { get }
    var isScanning: Bool { get }
    var isRefreshing: Bool { get }
    var status: String { get }
    var onChange: (() -> Void)? { get set }
    func start(selectedID: String)
    func stop()
    func refresh()
    func scan()
    func connect(_ id: String)
}

extension BluetoothBatteryService: BluetoothBatteryProviding {}

/// 将专用鼠标/键盘三模（有线 / 2.4G / 蓝牙）与通用蓝牙读数放在同一个设备列表中，
/// 保证每个物理设备只展示一张卡片；托盘只显示选中设备，开启低电量通知时后台监控所有已连接设备。
@MainActor
final class DeviceBatteryMonitor {
    let mouse: MouseBatteryMonitor
    let keyboard: MouseBatteryMonitor
    let bluetooth: any BluetoothBatteryProviding
    private(set) var selectedID = BatteryDevice.mouseID
    private var selectedName = "MCHOSE A5 Pro Max"
    private(set) var isEnabled = false
    private(set) var lowBatteryAlertEnabled = false
    private var browsing = false
    private var lastA5BluetoothConnected = false
    private var lastG87BluetoothConnected = false
    private var lowBatteryTracker = LowBatteryAlertTracker()
    var onChange: (() -> Void)?
    var onLowBatteryAlerts: (([LowBatteryAlert]) -> Void)?

    convenience init() {
        let keyboardService = MCHOSEKeyboardBatteryService()
        self.init(mouse: MouseBatteryMonitor(),
                  keyboard: MouseBatteryMonitor { keyboardService.readBattery(completion: $0) },
                  bluetooth: BluetoothBatteryService())
    }

    init(mouse: MouseBatteryMonitor,
         keyboard: MouseBatteryMonitor? = nil,
         bluetooth: any BluetoothBatteryProviding) {
        self.mouse = mouse
        self.keyboard = keyboard ?? MouseBatteryMonitor { completion in
            completion(.failure(.transport("未检测到 MCHOSE G87 V3（请插入 2.4G 接收器或连接数据线）")))
        }
        self.bluetooth = bluetooth
        self.mouse.onChange = { [weak self] in self?.handleDeviceUpdate() }
        self.keyboard.onChange = { [weak self] in self?.handleDeviceUpdate() }
        self.bluetooth.onChange = { [weak self] in self?.handleDeviceUpdate() }
    }

    private func matchedBluetoothDevices(where predicate: (BatteryDevice) -> Bool) -> [BatteryDevice] {
        bluetooth.devices.values
            .filter(predicate)
            .sorted { lhs, rhs in
                if lhs.connection == .connected && rhs.connection != .connected { return true }
                if rhs.connection == .connected && lhs.connection != .connected { return false }
                if lhs.connection == .connecting && rhs.connection != .connecting { return true }
                if rhs.connection == .connecting && lhs.connection != .connecting { return false }
                let lTime = lhs.reading?.timestamp ?? .distantPast
                let rTime = rhs.reading?.timestamp ?? .distantPast
                if lTime != rTime { return lTime > rTime }
                return lhs.id < rhs.id
            }
    }

    /// 将三模设备（有线 / 2.4G / 蓝牙）合并为单张设备卡片。
    private func unifiedTriModeDevice(
        id: String,
        name: String,
        kind: String,
        hidMonitor: MouseBatteryMonitor,
        wiredProductID: Int,
        hidModeLabel: (Int) -> String,
        btMatches: [BatteryDevice]
    ) -> BatteryDevice {
        let hidConnected = hidMonitor.reading != nil && hidMonitor.lastError == nil
        let hidIsWired = hidMonitor.reading?.productID == wiredProductID
        let activeBT = btMatches.first { $0.connection == .connected }
        let connectingBT = btMatches.first { $0.connection == .connecting }

        // 有线直连优先；若当前并非有线且蓝牙处于实时已连接状态（蓝牙每分钟刷新），优先采用蓝牙读数。
        if hidConnected && (hidIsWired || activeBT == nil) {
            let modeLabel = hidModeLabel(hidMonitor.reading?.productID ?? 0)
            return BatteryDevice(
                id: id,
                name: name,
                kind: kind,
                connection: .connected,
                reading: hidMonitor.reading,
                message: nil,
                source: "有线 / 2.4G / 蓝牙 · 当前：\(modeLabel)"
            )
        }

        if let activeBT {
            let reading: BatteryReading?
            let message: String?
            if let btReading = activeBT.reading {
                reading = btReading
                message = activeBT.message
            } else if let hidReading = hidMonitor.reading {
                reading = hidReading
                message = "蓝牙暂未获取到新电量，保留上次读数。"
            } else {
                reading = nil
                message = activeBT.message
            }
            return BatteryDevice(
                id: id,
                name: name,
                kind: kind,
                connection: .connected,
                reading: reading,
                components: activeBT.components,
                message: message,
                source: "有线 / 2.4G / 蓝牙 · 当前：蓝牙"
            )
        }

        let latestBTReading = btMatches.compactMap(\.reading).max { $0.timestamp < $1.timestamp }
        let latestReading: BatteryReading? = {
            switch (hidMonitor.reading, latestBTReading) {
            case let (hid?, bt?): return hid.timestamp >= bt.timestamp ? hid : bt
            case let (hid?, nil): return hid
            case let (nil, bt?): return bt
            case (nil, nil): return nil
            }
        }()

        if connectingBT != nil {
            return BatteryDevice(
                id: id,
                name: name,
                kind: kind,
                connection: .connecting,
                reading: latestReading,
                message: nil,
                source: "有线 / 2.4G / 蓝牙"
            )
        }

        return BatteryDevice(
            id: id,
            name: name,
            kind: kind,
            connection: .disconnected,
            reading: latestReading,
            message: hidMonitor.lastError?.localizedDescription,
            source: "有线 / 2.4G / 蓝牙"
        )
    }

    private func buildDeviceState() -> (devices: [BatteryDevice], aliasMap: [String: String]) {
        let btA5Matches = matchedBluetoothDevices(where: BatteryDevice.isMCHOSEA5Bluetooth)
        let btG87Matches = matchedBluetoothDevices(where: BatteryDevice.isMCHOSEG87V3Bluetooth)
        let absorbedIDs = Set(btA5Matches.map(\.id) + btG87Matches.map(\.id))

        let mouseDevice = unifiedTriModeDevice(
            id: BatteryDevice.mouseID,
            name: "MCHOSE A5 Pro Max",
            kind: "鼠标",
            hidMonitor: mouse,
            wiredProductID: 0xF019,
            hidModeLabel: { pid in
                switch pid {
                case 0xF019: return "有线"
                case 0xF013: return "2.4G（1K）"
                case 0xF015: return "2.4G（4K）"
                default: return "2.4G"
                }
            },
            btMatches: btA5Matches
        )

        let keyboardDevice = unifiedTriModeDevice(
            id: BatteryDevice.keyboardID,
            name: "MCHOSE G87 V3",
            kind: "键盘",
            hidMonitor: keyboard,
            wiredProductID: MCHOSEKeyboardBatteryService.wiredProductID,
            hidModeLabel: { pid in
                pid == MCHOSEKeyboardBatteryService.wiredProductID ? "有线" : "2.4G"
            },
            btMatches: btG87Matches
        )

        let remainingRaw = bluetooth.devices.values.filter { !absorbedIDs.contains($0.id) }
        let consolidated = BatteryDevice.consolidate(Array(remainingRaw))
        var aliasMap = consolidated.aliasMap
        for bt in btA5Matches { aliasMap[bt.id] = BatteryDevice.mouseID }
        for bt in btG87Matches { aliasMap[bt.id] = BatteryDevice.keyboardID }

        let others = consolidated.devices.sorted {
            if $0.connection == .connected && $1.connection != .connected { return true }
            if $1.connection == .connected && $0.connection != .connected { return false }
            return $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        var result = [mouseDevice, keyboardDevice] + others
        let effectiveID = resolveSelectedID(aliasMap: aliasMap)
        if !result.contains(where: { $0.id == effectiveID }) {
            result.append(BatteryDevice(id: effectiveID, name: selectedName,
                                        kind: BatteryDevice.kind(name: selectedName),
                                        message: "已记住选择，设备当前不可用。请连接设备后刷新。"))
        }
        return (result, aliasMap)
    }

    private func resolveSelectedID(aliasMap: [String: String]) -> String {
        if let mapped = aliasMap[selectedID] { return mapped }
        if selectedID.hasPrefix("bt:") || selectedID.hasPrefix("ble:") {
            let compact = selectedName.lowercased().filter { $0.isLetter || $0.isNumber }
            if compact.contains("mchosea5") { return BatteryDevice.mouseID }
            if compact.contains("g87v3") { return BatteryDevice.keyboardID }
        }
        return selectedID
    }

    var devices: [BatteryDevice] { buildDeviceState().devices }

    var effectiveSelectedID: String {
        let state = buildDeviceState()
        return resolveSelectedID(aliasMap: state.aliasMap)
    }

    var selectedDevice: BatteryDevice {
        let state = buildDeviceState()
        let targetID = resolveSelectedID(aliasMap: state.aliasMap)
        return state.devices.first { $0.id == targetID }!
    }
    var reading: BatteryReading? { selectedDevice.reading }
    var isStale: Bool { selectedDevice.isStale }
    var isRefreshing: Bool {
        switch effectiveSelectedID {
        case BatteryDevice.mouseID:
            return mouse.isRefreshing || (mouse.lastError != nil && bluetooth.isRefreshing)
        case BatteryDevice.keyboardID:
            return keyboard.isRefreshing || bluetooth.isRefreshing
        default:
            return bluetooth.isRefreshing
        }
    }
    var lowBatteryDevices: [BatteryDevice] {
        devices.filter {
            $0.connection == .connected && !$0.isStale &&
            ($0.reading.map { !$0.charging && $0.percent <= LowBatteryAlertTracker.defaultThreshold } ?? false)
        }
    }
    var statusText: String {
        let device = selectedDevice
        return "\(device.name) · \(isRefreshing ? "正在读取…" : device.detail)"
    }
    var toolTip: String {
        var lines = ["LuckyPet · 久坐提醒", statusText]
        if let reading { lines.append("更新于 \(MouseBatteryMonitor.timeFormatter.string(from: reading.timestamp))") }
        if !selectedDevice.components.isEmpty { lines.append(selectedDevice.components.joined(separator: " · ")) }
        if let message = selectedDevice.message { lines.append(message) }
        let low = lowBatteryDevices
        if !low.isEmpty {
            let summary = low.compactMap { d in d.reading.map { "\(d.name) \($0.percent)%" } }.joined(separator: "、")
            if !summary.isEmpty { lines.append("低电量设备：\(summary)") }
        }
        if BatteryDevice.isDedicatedHID(effectiveSelectedID) {
            lines.append("有线 / 2.4G 每小时自动刷新；蓝牙每分钟同步系统电量")
        } else {
            lines.append("每分钟同步系统电量；支持的 BLE 设备自动推送")
        }
        return lines.joined(separator: "\n")
    }

    func configure(enabled: Bool, selectedID: String?, selectedName: String?,
                   lowBatteryAlertEnabled: Bool? = nil) {
        self.selectedID = selectedID ?? BatteryDevice.mouseID
        self.selectedName = selectedName ?? "MCHOSE A5 Pro Max"
        isEnabled = enabled
        if let lowBatteryAlertEnabled {
            if !lowBatteryAlertEnabled { lowBatteryTracker.reset() }
            self.lowBatteryAlertEnabled = lowBatteryAlertEnabled
        }
        synchronizeServices()
        handleDeviceUpdate()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        synchronizeServices()
        onChange?()
    }

    func setLowBatteryAlertEnabled(_ enabled: Bool) {
        guard lowBatteryAlertEnabled != enabled else { return }
        lowBatteryAlertEnabled = enabled
        if !enabled { lowBatteryTracker.reset() }
        synchronizeServices()
        handleDeviceUpdate()
    }

    func setBrowsing(_ browsing: Bool) {
        self.browsing = browsing
        synchronizeServices()
        onChange?()
    }

    private func handleDeviceUpdate() {
        let mouseBTConnected = matchedBluetoothDevices(where: BatteryDevice.isMCHOSEA5Bluetooth)
            .contains { $0.connection == .connected }
        if lastA5BluetoothConnected && !mouseBTConnected && mouse.isEnabled && !mouse.isRefreshing {
            lastA5BluetoothConnected = false
            mouse.refresh()
        } else {
            lastA5BluetoothConnected = mouseBTConnected
        }

        let g87BTConnected = matchedBluetoothDevices(where: BatteryDevice.isMCHOSEG87V3Bluetooth)
            .contains { $0.connection == .connected }
        if lastG87BluetoothConnected && !g87BTConnected && keyboard.isEnabled && !keyboard.isRefreshing {
            // 蓝牙断开时主动探测一次有线 / 2.4G，切换模式无需等待 1 小时周期。
            lastG87BluetoothConnected = false
            keyboard.refresh()
        } else {
            lastG87BluetoothConnected = g87BTConnected
        }

        // 仅选中专用鼠标且关闭低电量通知时：若有线/2.4G 未检测到鼠标，自动启用蓝牙回退读取蓝牙模式电量。
        if isEnabled && effectiveSelectedID == BatteryDevice.mouseID && mouse.lastError != nil &&
            !browsing && !lowBatteryAlertEnabled {
            bluetooth.start(selectedID: BatteryDevice.mouseID)
        }

        onChange?()
        guard lowBatteryAlertEnabled else { return }
        let alerts = lowBatteryTracker.evaluate(devices: devices)
        if !alerts.isEmpty {
            onLowBatteryAlerts?(alerts)
        }
    }

    private func synchronizeServices() {
        let targetID = effectiveSelectedID
        let mouseNeedsBTFallback = (targetID == BatteryDevice.mouseID) && (mouse.lastError != nil)
        mouse.setEnabled((isEnabled && targetID == BatteryDevice.mouseID) || browsing || lowBatteryAlertEnabled)
        keyboard.setEnabled((isEnabled && targetID == BatteryDevice.keyboardID) || browsing || lowBatteryAlertEnabled)
        // 仅选中专用鼠标且有线/2.4G 正常（关闭低电量通知）时不初始化蓝牙；其余场景启用蓝牙同步。
        if (isEnabled && (targetID != BatteryDevice.mouseID || mouseNeedsBTFallback)) || browsing || lowBatteryAlertEnabled {
            bluetooth.start(selectedID: targetID)
        } else { bluetooth.stop() }
    }

    func refresh() {
        let targetID = effectiveSelectedID
        let mouseNeedsBTFallback = (targetID == BatteryDevice.mouseID) && (mouse.lastError != nil)
        if browsing || lowBatteryAlertEnabled || targetID == BatteryDevice.mouseID { mouse.refresh() }
        if browsing || lowBatteryAlertEnabled || targetID == BatteryDevice.keyboardID { keyboard.refresh() }
        if browsing || lowBatteryAlertEnabled || targetID != BatteryDevice.mouseID || mouseNeedsBTFallback {
            bluetooth.refresh()
        }
    }
}
