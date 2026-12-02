import Foundation
import CoreFoundation

enum BatteryConnection: String {
    case connected = "已连接", connecting = "连接中…", disconnected = "未连接", nearby = "附近设备"
}

struct BatteryDevice {
    static let mouseID = "mchose:usb"
    static let keyboardID = "mchose:g87v3:usb"

    static func isDedicatedHID(_ id: String) -> Bool {
        id == mouseID || id == keyboardID
    }

    static func isMCHOSEA5Bluetooth(_ device: BatteryDevice) -> Bool {
        guard device.id.hasPrefix("bt:") || device.id.hasPrefix("ble:") else { return false }
        let compact = device.name.lowercased().filter { $0.isLetter || $0.isNumber }
        guard compact.contains("mchosea5") else { return false }
        return device.kind == "鼠标" || device.kind == "蓝牙设备"
    }

    static func isMCHOSEG87V3Bluetooth(_ device: BatteryDevice) -> Bool {
        guard device.id.hasPrefix("bt:") || device.id.hasPrefix("ble:") else { return false }
        if device.vendorID == 0x07D7 && device.productID == 0xEFFF { return true }
        let compact = device.name.lowercased().filter { $0.isLetter || $0.isNumber }
        return compact.contains("g87v3")
    }

    /// 去除常见多通道 / 双协议蓝牙后缀（如 "-1"、" 5.0"、" BT2"、" BLE"），用于把同一物理设备的不同蓝牙通道合并为一张卡片。
    static func canonicalChannelBase(name: String) -> (base: String, stripped: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", false) }
        let patterns = [
            #"(?i)[\s\-_]+(bt\s*)?(3\.0|4\.0|5\.0|5\.1|5\.2|5\.3|ble)$"#,
            #"(?i)[\s\-_]+bt[\s\-_]?[1-4]$"#,
            #"[\-_][1-4]$"#
        ]
        var current = trimmed
        var stripped = false
        for pattern in patterns {
            if let range = current.range(of: pattern, options: .regularExpression) {
                let candidate = String(current[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.filter({ $0.isLetter || $0.isNumber }).count >= 2 {
                    current = candidate
                    stripped = true
                }
            }
        }
        let key = current.lowercased().filter { $0.isLetter || $0.isNumber }
        return (key, stripped)
    }

    private static func kindsCompatible(_ lhs: String, _ rhs: String) -> Bool {
        lhs == rhs || lhs == "蓝牙设备" || rhs == "蓝牙设备"
    }

    private static func preferredReading(_ lhs: BatteryReading?, _ rhs: BatteryReading?) -> BatteryReading? {
        switch (lhs, rhs) {
        case let (a?, b?): return a.timestamp >= b.timestamp ? a : b
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    private static func mergeSecondary(_ secondary: BatteryDevice, into primary: inout BatteryDevice) {
        if primary.kind == "蓝牙设备", secondary.kind != "蓝牙设备" {
            primary.kind = secondary.kind
        }
        if primary.vendorID == nil { primary.vendorID = secondary.vendorID }
        if primary.productID == nil { primary.productID = secondary.productID }
        if secondary.connection == .connected && primary.connection != .connected {
            primary.connection = .connected
        } else if secondary.connection == .connecting && primary.connection == .disconnected {
            primary.connection = .connecting
        }
        let primaryFresh = primary.connection == .connected && !primary.isStale && primary.reading != nil
        let secondaryFresh = secondary.connection == .connected && !secondary.isStale && secondary.reading != nil
        if secondaryFresh && !primaryFresh {
            primary.reading = secondary.reading
            primary.message = secondary.message
            if primary.components.isEmpty { primary.components = secondary.components }
        } else if secondaryFresh && primaryFresh,
                  let pRead = primary.reading, let sRead = secondary.reading,
                  sRead.timestamp > pRead.timestamp {
            primary.reading = sRead
            primary.message = secondary.message
            if !secondary.components.isEmpty { primary.components = secondary.components }
        } else if primary.reading == nil, let sRead = secondary.reading {
            primary.reading = sRead
            if primary.connection == .connected && secondary.connection != .connected {
                primary.message = "当前连接暂未提供新电量，保留上次读数。"
            }
        }
        if primary.components.isEmpty && !secondary.components.isEmpty && primary.connection == .connected {
            primary.components = secondary.components
        }
    }

    /// 通用单设备去重：
    /// 1. 同一设备的不同传输层（bt: 与 ble: / gc:）合并到稳定的 bt: 条目；
    /// 2. 同一设备的多通道 / 双协议蓝牙槽位（如 XXX-1/2、XXX 3.0/5.0，且不同时多路已连接）合并为单张卡片；
    /// 3. 同时连接的同名不同地址设备保持隔离，不串电量。
    static func consolidate(_ rawDevices: [BatteryDevice]) -> (devices: [BatteryDevice], aliasMap: [String: String]) {
        var aliasMap: [String: String] = [:]
        let btDevices = rawDevices.filter { $0.id.hasPrefix("bt:") }

        // 第一步：合并同一物理设备的多通道 / 双协议蓝牙槽位（如 G75-1/2、Mouse 3.0/5.0）。
        var groupedBT: [BatteryDevice] = []
        var consumedIndices: Set<Int> = []
        for i in btDevices.indices {
            if consumedIndices.contains(i) { continue }
            let infoI = canonicalChannelBase(name: btDevices[i].name)
            guard !infoI.base.isEmpty else {
                groupedBT.append(btDevices[i])
                consumedIndices.insert(i)
                continue
            }
            var groupIndices = [i]
            for j in (i + 1)..<btDevices.count where !consumedIndices.contains(j) {
                let infoJ = canonicalChannelBase(name: btDevices[j].name)
                guard infoJ.base == infoI.base,
                      kindsCompatible(btDevices[i].kind, btDevices[j].kind),
                      (infoI.stripped || infoJ.stripped) else { continue }
                groupIndices.append(j)
            }
            let connectedCount = groupIndices.filter { btDevices[$0].connection == .connected }.count
            // 多台物理设备同时在线时不合并，保证同名不同设备隔离。
            if groupIndices.count == 1 || connectedCount > 1 {
                groupedBT.append(btDevices[i])
                consumedIndices.insert(i)
                continue
            }
            for idx in groupIndices { consumedIndices.insert(idx) }
            let sortedGroup = groupIndices.map { btDevices[$0] }.sorted { lhs, rhs in
                if lhs.connection == .connected && rhs.connection != .connected { return true }
                if rhs.connection == .connected && lhs.connection != .connected { return false }
                if lhs.connection == .connecting && rhs.connection != .connecting { return true }
                if rhs.connection == .connecting && lhs.connection != .connecting { return false }
                let lTime = lhs.reading?.timestamp ?? .distantPast
                let rTime = rhs.reading?.timestamp ?? .distantPast
                if lTime != rTime { return lTime > rTime }
                return lhs.id < rhs.id
            }
            var primary = sortedGroup[0]
            for extra in sortedGroup.dropFirst() {
                mergeSecondary(extra, into: &primary)
                aliasMap[extra.id] = primary.id
            }
            groupedBT.append(primary)
        }

        // 第二步：将 ble: / gc: 合并到唯一匹配的 bt: 设备。
        var otherDevices: [BatteryDevice] = []
        for device in rawDevices where !device.id.hasPrefix("bt:") {
            let key = canonicalChannelBase(name: device.name).base
            let matches: [Int]
            if !key.isEmpty {
                matches = groupedBT.indices.filter { idx in
                    let bt = groupedBT[idx]
                    guard kindsCompatible(bt.kind, device.kind) else { return false }
                    let btKey = canonicalChannelBase(name: bt.name).base
                    if btKey == key { return true }
                    // GameController 常返回品牌/通用名（如 "Xbox Wireless Controller"），仅当存在唯一已连接手柄时合并。
                    return device.id.hasPrefix("gc:") && bt.kind == "手柄" && bt.connection == .connected &&
                        groupedBT.filter({ $0.kind == "手柄" && $0.connection == .connected }).count == 1
                }
            } else {
                matches = []
            }
            if matches.count == 1 {
                let idx = matches[0]
                mergeSecondary(device, into: &groupedBT[idx])
                aliasMap[device.id] = groupedBT[idx].id
            } else {
                otherDevices.append(device)
            }
        }

        return (groupedBT + otherDevices, aliasMap)
    }

    let id: String
    var name: String
    var kind: String = "蓝牙设备"
    var connection: BatteryConnection = .disconnected
    var reading: BatteryReading?
    var components: [String] = []
    var message: String?
    var source: String? = nil
    var vendorID: Int? = nil
    var productID: Int? = nil

    var symbol: String {
        switch kind {
        case "鼠标": return "computermouse"
        case "键盘": return "keyboard"
        case "手柄": return "gamecontroller"
        case "耳机": return "headphones"
        default: return "antenna.radiowaves.left.and.right"
        }
    }

    var isStale: Bool { reading != nil && (connection != .connected || message != nil) }

    var detail: String {
        var parts = [connection.rawValue]
        if let reading {
            parts.append("\(reading.percent)%" + (isStale ? " · 上次读数" : ""))
            if reading.charging { parts.append("充电中") }
        } else {
            parts.append(connection == .connected ? "未提供电量" : "电量未知")
        }
        return parts.joined(separator: " · ")
    }

    static func kind(name: String, type: String = "") -> String {
        let text = (name + " " + type).lowercased()
        if ["keyboard", "键盘"].contains(where: text.contains) { return "键盘" }
        if ["controller", "gamepad", "dualshock", "dualsense", "xbox", "手柄"].contains(where: text.contains) { return "手柄" }
        if ["head", "airpods", "buds", "beats", "earphone", "耳机", "音频", "audio"].contains(where: text.contains) { return "耳机" }
        if ["mouse", "mchose", "trackpad", "鼠标"].contains(where: text.contains) { return "鼠标" }
        return "蓝牙设备"
    }
}

struct LowBatteryAlert: Equatable {
    let deviceID: String
    let deviceName: String
    let deviceKind: String
    let percent: Int
    let components: [String]

    var notificationTitle: String { "设备电量不足" }

    var notificationBody: String {
        var text = "\(deviceName) 当前电量 \(percent)%"
        if !components.isEmpty {
            text += "（\(components.joined(separator: " · "))）"
        }
        return text + "，请及时充电。"
    }
}

/// 跟踪所有已连接设备的低电量状态：任一设备电量降至阈值及以下时触发一次提醒，
/// 充电中或读数过期时不误报，电量回升到安全余量后再重新武装，避免临界值抖动重复刷屏。
struct LowBatteryAlertTracker {
    static let defaultThreshold = 30
    static let defaultResetMargin = 5

    let threshold: Int
    let resetThreshold: Int
    private(set) var alertedDeviceIDs: Set<String> = []

    init(threshold: Int = defaultThreshold, resetMargin: Int = defaultResetMargin) {
        self.threshold = threshold
        self.resetThreshold = min(100, threshold + max(1, resetMargin))
    }

    mutating func reset() {
        alertedDeviceIDs.removeAll()
    }

    mutating func evaluate(devices: [BatteryDevice]) -> [LowBatteryAlert] {
        var alerts: [LowBatteryAlert] = []
        for device in devices {
            guard device.connection == .connected,
                  !device.isStale,
                  let reading = device.reading else { continue }

            if reading.charging {
                if reading.percent > threshold {
                    alertedDeviceIDs.remove(device.id)
                }
                continue
            }

            if reading.percent >= resetThreshold {
                alertedDeviceIDs.remove(device.id)
                continue
            }

            if reading.percent <= threshold, !alertedDeviceIDs.contains(device.id) {
                alertedDeviceIDs.insert(device.id)
                alerts.append(LowBatteryAlert(
                    deviceID: device.id,
                    deviceName: device.name,
                    deviceKind: device.kind,
                    percent: reading.percent,
                    components: device.components
                ))
            }
        }
        return alerts
    }
}

/// 优先按蓝牙地址合并系统数据；HID 只有在设备名唯一时才允许回退关联，避免同名外设串电量。
enum BluetoothBatterySnapshot {
    static func address(_ value: String) -> String? {
        let compact = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        guard compact.count == 12, compact.allSatisfy({ $0.isHexDigit }) else { return nil }
        return compact
    }

    static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue.rounded() == number.doubleValue else { return nil }
            return number.intValue
        }
        if let raw = value as? String {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            guard !token.isEmpty else { return nil }
            if token.lowercased().hasPrefix("0x") {
                return Int(token.dropFirst(2), radix: 16)
            }
            return Int(token)
        }
        return nil
    }

    static func percent(_ value: Any?) -> Int? {
        let number: Int?
        if let value = value as? NSNumber {
            guard CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite,
                  value.doubleValue.rounded() == value.doubleValue, (0...100).contains(value.doubleValue) else { return nil }
            number = value.intValue
        }
        else if let value = value as? String {
            number = Int(value.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
        } else { number = nil }
        guard let number, (0...100).contains(number) else { return nil }
        return number
    }

    /// macOS 在不同版本中会把 HID 电量写成百分数（92）、带百分号的字符串
    ///（"92%"），或者写成 0…1 的比例（0.92）。比例只在字段名明确是
    /// BatteryLevel 时解释，避免把普通的小数误当成电量。
    static func percent(_ value: Any?, key: String) -> Int? {
        let key = key.lowercased()
        if key.contains("level"), !key.contains("percent") {
            if let number = value as? NSNumber,
               CFGetTypeID(number) != CFBooleanGetTypeID(),
               number.doubleValue.isFinite, (0...1).contains(number.doubleValue),
               number.doubleValue != 0, number.doubleValue != 1 {
                return Int((number.doubleValue * 100).rounded())
            }
            if let string = value as? String,
               let number = Double(string.trimmingCharacters(in: .whitespacesAndNewlines)),
               (0...1).contains(number), number != 0, number != 1 {
                return Int((number * 100).rounded())
            }
        }
        return percent(value)
    }

    private static func batteryLevels(in value: Any) -> [(String, Int)] {
        var result: [(String, Int)] = []
        if let dictionary = value as? [String: Any] {
            for (key, raw) in dictionary {
                let normalized = key.lowercased()
                if normalized.contains("battery"), let value = percent(raw, key: key) {
                    let label: String
                    if normalized.contains("left") { label = "左耳" }
                    else if normalized.contains("right") { label = "右耳" }
                    else if normalized.contains("case") || normalized.contains("chargingbox") {
                        label = "充电盒"
                    } else { label = "电量" }
                    result.append((label, value))
                } else {
                    result.append(contentsOf: batteryLevels(in: raw))
                }
            }
        } else if let array = value as? [Any] {
            for item in array { result.append(contentsOf: batteryLevels(in: item)) }
        }
        return result
    }

    private static func deviceEntries(_ value: Any) -> [(String, [String: Any])] {
        if let entries = value as? [[String: Any]] {
            return entries.flatMap { dictionary in
                dictionary.compactMap { name, raw in
                    guard let info = raw as? [String: Any] else { return nil }
                    return (name, info)
                }
            }
        }
        if let dictionary = value as? [String: Any] {
            return dictionary.compactMap { name, raw in
                guard let info = raw as? [String: Any] else { return nil }
                return (name, info)
            }
        }
        return []
    }

    private static func rawAddress(in info: [String: Any]) -> String? {
        let keys = ["device_address", "deviceAddress", "BluetoothAddress", "BD_ADDR",
                    "bluetooth_address", "address"]
        for key in keys {
            if let value = info[key] as? String { return value }
        }
        let normalized = info.reduce(into: [String: Any]()) { result, item in
            result[item.key.lowercased()] = item.value
        }
        for key in ["device_address", "deviceaddress", "bluetoothaddress", "bd_addr", "bluetooth_address", "address"] {
            if let value = normalized[key] as? String { return value }
        }
        return nil
    }

    static func devices(from data: Data, date: Date = Date()) -> [BatteryDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var result: [BatteryDevice] = []
        for controller in controllers {
            for (section, connection) in [("device_connected", BatteryConnection.connected),
                                           ("device_not_connected", .disconnected)] {
                guard let value = controller[section] else { continue }
                for (name, info) in deviceEntries(value) {
                    guard let rawAddress = rawAddress(in: info),
                          let address = address(rawAddress) else { continue }
                    var device = BatteryDevice(id: "bt:\(address)", name: name,
                                               kind: BatteryDevice.kind(name: name, type: info["device_minorType"] as? String ?? ""),
                                               connection: connection,
                                               vendorID: integer(info["device_vendorID"]),
                                               productID: integer(info["device_productID"]))
                    // 左右耳的较低电量作为托盘读数，充电盒单独列出。
                    let levels = batteryLevels(in: info)
                    device.components = connection == .connected ? levels.map { "\($0.0) \($0.1)%" } : []
                    let ears = levels.filter { $0.0 == "左耳" || $0.0 == "右耳" }
                    let main = levels.first { $0.0 == "电量" }?.1
                    // 只有充电盒电量时，不把它冒充为耳机电量。
                    if connection == .connected, let level = ears.map({ $0.1 }).min() ?? main {
                        device.reading = BatteryReading(percent: level, charging: false, timestamp: date,
                                                        productName: name, productID: device.productID ?? 0)
                    }
                    result.append(device)
                }
            }
        }
        return result
    }

    private static func normalizedName(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func accessoryPercent(in info: [String: Any]) -> Int? {
        guard let current = integer(info["Current Capacity"]) else { return nil }
        if let maxCap = integer(info["Max Capacity"]), maxCap > 0 {
            let scaled = Int((Double(current) / Double(maxCap) * 100.0).rounded())
            return (0...100).contains(scaled) ? scaled : nil
        }
        return (0...100).contains(current) ? current : nil
    }

    private static func accessoryCharging(in info: [String: Any]) -> Bool {
        if let flag = info["Is Charging"] as? Bool { return flag }
        if let state = info["Power Source State"] as? String,
           state.lowercased() == "ac power" {
            let charged = (info["Is Charged"] as? Bool) ?? false
            return !charged
        }
        return false
    }

    /// 合并 macOS IOKit 配件电源（IOPSCopyPowerSourcesByType(kIOPSSourceTypeAccessories)）。
    /// BLE HID 键盘/鼠标（如 MCHOSE G87 V3）通常不会出现在 system_profiler 电量字段中，
    /// 而是由系统 BTLEServer 写入配件电源；这里仅更新已连接的蓝牙设备，忽略断连缓存与独立充电盒。
    static func mergeAccessoryPowerSources(
        _ sources: [[String: Any]],
        into devices: inout [BatteryDevice],
        uniqueIDToDeviceID: [String: String] = [:],
        date: Date = Date()
    ) {
        let normalizedMap = uniqueIDToDeviceID.reduce(into: [String: String]()) { map, item in
            map[item.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()] = item.value
        }
        let connected = devices.indices.filter { devices[$0].connection == .connected }
        guard !connected.isEmpty else { return }

        for info in sources {
            guard let type = info["Type"] as? String,
                  type.lowercased() == "accessory source" else { continue }
            if let present = info["Is Present"] as? Bool, !present { continue }

            let partID = (info["Part Identifier"] as? String ?? "").lowercased()
            let category = info["Accessory Category"] as? String ?? ""
            if partID == "case" || category.lowercased().contains("case") { continue }

            let accessoryID = (info["Accessory Identifier"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let transport = (info["Transport Type"] as? String ?? "").lowercased()
            let isBluetoothTransport = transport.contains("bluetooth")
            let mappedDeviceID = accessoryID.flatMap { normalizedMap[$0] }
            if mappedDeviceID == nil && !isBluetoothTransport { continue }

            var percent: Int?
            var charging = accessoryCharging(in: info)
            var components: [String] = []

            if let parts = info["Combined Parts"] as? [[String: Any]], !parts.isEmpty {
                var earLevels: [Int] = []
                var anyCharging = false
                for part in parts {
                    let subPart = (part["Part Identifier"] as? String ?? "").lowercased()
                    if subPart == "case" { continue }
                    guard let partPercent = accessoryPercent(in: part) else { continue }
                    if subPart == "left" {
                        earLevels.append(partPercent)
                        components.append("左耳 \(partPercent)%")
                    } else if subPart == "right" {
                        earLevels.append(partPercent)
                        components.append("右耳 \(partPercent)%")
                    }
                    if accessoryCharging(in: part) { anyCharging = true }
                }
                percent = earLevels.min() ?? accessoryPercent(in: info)
                charging = anyCharging || charging
            } else {
                percent = accessoryPercent(in: info)
            }
            guard let percent else { continue }

            let vid = integer(info["Vendor ID"])
            let pid = integer(info["Product ID"])
            let name = info["Name"] as? String

            let index: Int? = mappedDeviceID.flatMap { wanted in
                devices.firstIndex { $0.id == wanted && $0.connection == .connected }
            } ?? {
                guard isBluetoothTransport else { return nil }
                if let vid, let pid, vid > 0, pid > 0 {
                    let idMatches = connected.filter {
                        devices[$0].vendorID == vid && devices[$0].productID == pid
                    }
                    if idMatches.count == 1 { return idMatches[0] }
                    if idMatches.count > 1, let name {
                        let target = normalizedName(name)
                        let refined = idMatches.filter { normalizedName(devices[$0].name) == target }
                        if refined.count == 1 { return refined[0] }
                    }
                }
                guard let name else { return nil }
                let target = normalizedName(name)
                guard !target.isEmpty else { return nil }
                let nameMatches = connected.filter { normalizedName(devices[$0].name) == target }
                return nameMatches.count == 1 ? nameMatches[0] : nil
            }()

            guard let index else { continue }
            let inferredKind = BatteryDevice.kind(name: devices[index].name, type: category)
            if inferredKind != "蓝牙设备" {
                devices[index].kind = inferredKind
            }
            if devices[index].vendorID == nil, let vid, vid > 0 { devices[index].vendorID = vid }
            if devices[index].productID == nil, let pid, pid > 0 { devices[index].productID = pid }
            if devices[index].reading == nil {
                devices[index].reading = BatteryReading(
                    percent: percent,
                    charging: charging,
                    timestamp: date,
                    productName: devices[index].name,
                    productID: pid ?? devices[index].productID ?? 0
                )
                if devices[index].components.isEmpty && !components.isEmpty {
                    devices[index].components = components
                }
            }
        }
    }
}
