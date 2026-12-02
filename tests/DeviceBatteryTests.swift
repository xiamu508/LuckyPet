import Cocoa

@MainActor
private final class TestBluetooth: BluetoothBatteryProviding {
    var devices: [String: BatteryDevice] = [:]
    var isScanning = false
    var isRefreshing = false
    var status = "蓝牙已开启。新耳机、键盘或手柄可在系统蓝牙设置中配对。"
    var onChange: (() -> Void)?
    var active = false
    var refreshes = 0
    var connectedID: String?
    func start(selectedID: String) { active = true }
    func stop() { active = false }
    func refresh() { refreshes += 1 }
    func scan() { isScanning = true; onChange?() }
    func connect(_ id: String) { connectedID = id; devices[id]?.connection = .connecting; onChange?() }
}

@main
struct DeviceBatteryTests {
    @MainActor
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixture = #"""
        {"SPBluetoothDataType":[{
          "device_connected":[
            {"AirPods Pro":{"device_address":"AA-BB-CC-DD-EE-01","device_minorType":"Headphones",
              "device_batteryLevelLeft":"72%","device_batteryLevelRight":"65%","device_batteryLevelCase":"90%"}},
            {"Magic Keyboard":{"device_address":"AA:BB:CC:DD:EE:02","device_minorType":"Keyboard","device_batteryLevelMain":"0%"}},
            {"同名设备":{"device_address":"AA-BB-CC-DD-EE-03","device_batteryLevelMain":"38%"}},
            {"同名设备":{"device_address":"AA-BB-CC-DD-EE-04","device_batteryLevelMain":"未提供"}},
            {"仅充电盒":{"device_address":"AA-BB-CC-DD-EE-06","device_batteryLevelCase":"80%"}}
          ],
          "device_not_connected":[
            {"Xbox Wireless Controller":{"device_address":"AA-BB-CC-DD-EE-05","device_batteryLevelMain":"91%"}}
          ]
        }]}
        """#
        let snapshot = BluetoothBatterySnapshot.devices(from: Data(fixture.utf8))
        precondition(snapshot.count == 6)
        let headphones = snapshot.first { $0.id == "bt:aabbccddee01" }!
        let keyboard = snapshot.first { $0.id == "bt:aabbccddee02" }!
        let controller = snapshot.first { $0.id == "bt:aabbccddee05" }!
        precondition(headphones.reading?.percent == 65 && headphones.components.count == 3)
        precondition(keyboard.reading?.percent == 0 && keyboard.kind == "键盘")
        precondition(controller.reading == nil && controller.connection == .disconnected && controller.kind == "手柄")
        precondition(snapshot.first { $0.id == "bt:aabbccddee04" }?.reading == nil, "不能把同名设备的电量混用")
        precondition(snapshot.first { $0.id == "bt:aabbccddee06" }?.reading == nil, "盒电量不能当作耳机电量")
        precondition(BluetoothBatterySnapshot.percent(true) == nil)
        precondition(BluetoothBatterySnapshot.percent(65.5) == nil)
        precondition(BluetoothBatterySnapshot.address("xAA-BB-CC-DD-EE-01") == nil)
        precondition(BluetoothBatterySnapshot.percent("101%") == nil)
        precondition(BluetoothBatterySnapshot.percent("-1%") == nil)
        precondition(BluetoothBatterySnapshot.percent("不支持") == nil)
        precondition(BluetoothBatterySnapshot.devices(from: Data("{}".utf8)).isEmpty)
        let alternateFixture = #"""
        {"SPBluetoothDataType":[{"device_connected":{
          "MCHOSE A5 5.0":{"BluetoothAddress":"AA:BB:CC:DD:EE:07","device_minorType":"Mouse",
            "battery":{"BatteryLevel":0.92}},
          "StadiaZHGY-1c91":{"BD_ADDR":"AA:BB:CC:DD:EE:08","device_minorType":"Controller",
            "BatteryPercent":88}
        }}]}
        """#
        let alternate = BluetoothBatterySnapshot.devices(from: Data(alternateFixture.utf8))
        precondition(alternate.first { $0.name == "MCHOSE A5 5.0" }?.reading?.percent == 92,
                     "HID 比例电量应转换成百分数")
        precondition(alternate.first { $0.name == "StadiaZHGY-1c91" }?.reading?.percent == 88 &&
                     alternate.first { $0.name == "StadiaZHGY-1c91" }?.kind == "手柄",
                     "手柄的系统电量字段应被识别")

        // 验证 macOS IOKit 配件电源（BLE 键盘如 MCHOSE G87 V3-1）合并、UUID/VID+PID/名称匹配与断连/充电盒防护。
        let bleKeyboardFixture = #"""
        {"SPBluetoothDataType":[{
          "device_connected":[
            {"G87 V3-1":{"device_address":"D0:F9:AE:64:07:AF","device_minorType":"Keyboard",
              "device_vendorID":"0x07D7","device_productID":"0xEFFF","device_services":"0x400020 < HID BLE >"}},
            {"同名键盘":{"device_address":"AA:BB:CC:DD:EE:11","device_minorType":"Keyboard"}},
            {"同名键盘":{"device_address":"AA:BB:CC:DD:EE:12","device_minorType":"Keyboard"}},
            {"Keychron K2":{"device_address":"AA:BB:CC:DD:EE:13"}}
          ],
          "device_not_connected":[
            {"AirPods":{"device_address":"D0:3E:07:DE:9E:62","device_minorType":"Headphones",
              "device_vendorID":"0x004C","device_productID":"0x2014"}}
          ]
        }]}
        """#
        var bleDevices = BluetoothBatterySnapshot.devices(from: Data(bleKeyboardFixture.utf8))
        precondition(bleDevices.first { $0.id == "bt:d0f9ae6407af" }?.vendorID == 2007 &&
                     bleDevices.first { $0.id == "bt:d0f9ae6407af" }?.productID == 61439,
                     "system_profiler 十六进制 VID/PID 应正确解析")
        let accessorySources: [[String: Any]] = [
            // 本机电池应被忽略
            ["Type": "InternalBattery", "Name": "InternalBattery-0", "Current Capacity": 85, "Max Capacity": 100],
            // 断连耳机在配件电源中的缓存不应写入
            ["Type": "Accessory Source", "Transport Type": "Bluetooth LE", "Accessory Category": "Headset",
             "Name": "AirPods", "Vendor ID": 76, "Product ID": 8212, "Current Capacity": 100, "Max Capacity": 100],
            // 独立充电盒不应写入主电量
            ["Type": "Accessory Source", "Transport Type": "Bluetooth LE", "Accessory Category": "Audio Battery Case",
             "Part Identifier": "Case", "Name": "AirPods 充电盒", "Current Capacity": 40, "Max Capacity": 100],
            // G87 V3-1 通过 PhysicalDeviceUniqueID 精确匹配
            ["Type": "Accessory Source", "Transport Type": "Bluetooth LE", "Accessory Category": "Keyboard",
             "Accessory Identifier": "71A51039-A670-F50A-33D7-B3AE894B018B", "Name": "G87 V3-1",
             "Vendor ID": 2007, "Product ID": 61439, "Current Capacity": 85, "Max Capacity": 100,
             "Power Source State": "Battery Power"],
            // 同名无唯一标识设备不能串电量
            ["Type": "Accessory Source", "Transport Type": "Bluetooth LE", "Accessory Category": "Keyboard",
             "Name": "同名键盘", "Current Capacity": 60, "Max Capacity": 100],
            // 唯一名称的已连接蓝牙键盘应匹配并识别充电状态与类型
            ["Type": "Accessory Source", "Transport Type": "Bluetooth LE", "Accessory Category": "Keyboard",
             "Name": "Keychron K2", "Current Capacity": 45, "Max Capacity": 100, "Is Charging": true]
        ]
        BluetoothBatterySnapshot.mergeAccessoryPowerSources(
            accessorySources,
            into: &bleDevices,
            uniqueIDToDeviceID: ["71a51039-a670-f50a-33d7-b3ae894b018b": "bt:d0f9ae6407af"]
        )
        let g87 = bleDevices.first { $0.id == "bt:d0f9ae6407af" }!
        precondition(g87.reading?.percent == 85 && g87.reading?.charging == false && g87.kind == "键盘",
                     "BLE 键盘 G87 V3-1 应通过配件电源读取到 85% 电量")
        precondition(bleDevices.first { $0.id == "bt:d03e07de9e62" }?.reading == nil,
                     "断连设备的配件电源缓存不能当作当前读数")
        precondition(bleDevices.first { $0.id == "bt:aabbccddee11" }?.reading == nil &&
                     bleDevices.first { $0.id == "bt:aabbccddee12" }?.reading == nil,
                     "同名设备缺少唯一标识时不能混用配件电源电量")
        let keychron = bleDevices.first { $0.id == "bt:aabbccddee13" }!
        precondition(keychron.reading?.percent == 45 && keychron.reading?.charging == true && keychron.kind == "键盘",
                     "唯一名称的已连接 BLE 键盘应读取电量、充电状态并修正设备类型")
        // 无 UUID 映射时也应支持通过 VID+PID 回退匹配
        var g87Fallback = BluetoothBatterySnapshot.devices(from: Data(bleKeyboardFixture.utf8))
        BluetoothBatterySnapshot.mergeAccessoryPowerSources(accessorySources, into: &g87Fallback)
        precondition(g87Fallback.first { $0.id == "bt:d0f9ae6407af" }?.reading?.percent == 85,
                     "缺少 IORegistry UUID 映射时应通过 VID+PID 匹配 BLE 键盘电量")

        // 验证 MCHOSE G87 V3 有线（0x2029）/ 2.4G（0x1015）QHW HID 协议封包、解包、校验与设备匹配。
        let qhwReq1 = MCHOSEKeyboardBatteryService.batteryRequest(sequence: 0x01)
        precondition(qhwReq1.count == 64 && Array(qhwReq1.prefix(9)) == [0x4D, 0x01, 0x03, 0x00, 0x04, 0x09, 0x00, 0x01, 0x0F],
                     "QHW 读电量请求帧与校验字节必须匹配协议")
        let qhwReqFF = MCHOSEKeyboardBatteryService.batteryRequest(sequence: 0xFF)
        precondition(Array(qhwReqFF.prefix(9)) == [0x4D, 0x01, 0x03, 0x00, 0x04, 0x09, 0x00, 0xFF, 0xF1])
        // 实机抓包：4D 01 03 02 04 09 00 01 00 51 5C -> 81%, 未充电
        var qhwResp = [UInt8](repeating: 0, count: 64)
        for (i, b) in [0x4D, 0x01, 0x03, 0x02, 0x04, 0x09, 0x00, 0x01, 0x00, 0x51, 0x5C].enumerated() { qhwResp[i] = UInt8(b) }
        let parsedDischarging = MCHOSEKeyboardBatteryService.parseBatteryResponse(qhwResp, expectedSequence: 0x01)
        precondition(parsedDischarging?.percent == 81 && parsedDischarging?.charging == false,
                     "G87 V3 正常放电应答解析应为 81% 且未充电")
        precondition(MCHOSEKeyboardBatteryService.parseBatteryResponse(qhwResp, expectedSequence: 0x02) == nil,
                     "序列号不匹配的应答必须拒绝")
        // 充电状态 1 = 充电中，重算 XOR 校验
        qhwResp[8] = 0x01
        qhwResp[9] = 0x40 // 64%
        qhwResp[10] = qhwResp[2...9].reduce(0, ^)
        let parsedCharging = MCHOSEKeyboardBatteryService.parseBatteryResponse(qhwResp, expectedSequence: 0x01)
        precondition(parsedCharging?.percent == 64 && parsedCharging?.charging == true,
                     "G87 V3 充电状态应正确识别")
        // 充满状态 2 = 已充满（charging == false）
        qhwResp[8] = 0x02
        qhwResp[9] = 100
        qhwResp[10] = qhwResp[2...9].reduce(0, ^)
        let parsedFull = MCHOSEKeyboardBatteryService.parseBatteryResponse(qhwResp, expectedSequence: 0x01)
        precondition(parsedFull?.percent == 100 && parsedFull?.charging == false)
        // 损坏校验字节必须拒绝
        qhwResp[10] ^= 0xFF
        precondition(MCHOSEKeyboardBatteryService.parseBatteryResponse(qhwResp, expectedSequence: 0x01) == nil)
        // 设备匹配：有线 0x2029 与 2.4G 0x1015 (G87) 命中，其它外设不误匹配
        precondition(MCHOSEKeyboardBatteryService.matchesG87V3(vendorID: 0x3837, productID: 0x2029, usagePage: 0xFF80, usage: 0x0001, productName: "G87 V3"))
        precondition(MCHOSEKeyboardBatteryService.matchesG87V3(vendorID: 0x3837, productID: 0x1015, usagePage: 0xFF80, usage: 0x0001, productName: "MCHOSE G87 V3 2.4G"))
        precondition(!MCHOSEKeyboardBatteryService.matchesG87V3(vendorID: 0x3837, productID: 0x1015, usagePage: 0xFF81, usage: 0x0001, productName: "MCHOSE G87 V3 2.4G"))
        precondition(!MCHOSEKeyboardBatteryService.matchesG87V3(vendorID: 0x3837, productID: 0x1015, usagePage: 0xFF80, usage: 0x0001, productName: "MCHOSE K87 V3 2.4G"))

        var callbacks: [(Result<BatteryReading, BatteryError>) -> Void] = []
        var kbCallbacks: [(Result<BatteryReading, BatteryError>) -> Void] = []
        let mouse = MouseBatteryMonitor { callbacks.append($0) }
        let g87Keyboard = MouseBatteryMonitor { kbCallbacks.append($0) }
        let bluetooth = TestBluetooth()
        bluetooth.devices = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0) })
        let monitor = DeviceBatteryMonitor(mouse: mouse, keyboard: g87Keyboard, bluetooth: bluetooth)
        monitor.configure(enabled: false, selectedID: nil, selectedName: nil)
        precondition(!mouse.isEnabled && !g87Keyboard.isEnabled && !bluetooth.active && callbacks.isEmpty && kbCallbacks.isEmpty)
        monitor.setEnabled(true)
        precondition(mouse.isEnabled && callbacks.count == 1 && !g87Keyboard.isEnabled && !bluetooth.active,
                     "只显示专用鼠标时不应启动蓝牙或请求蓝牙权限")
        // 选中三模统一键盘 G87 V3 时，应同时启用有线/2.4G 与蓝牙同步，并合并 G87 V3-1 蓝牙条目（不出现重复卡片）。
        let btG87 = BatteryDevice(
            id: "bt:d0f9ae6407af",
            name: "G87 V3-1",
            kind: "键盘",
            connection: .disconnected,
            vendorID: 0x07D7,
            productID: 0xEFFF
        )
        bluetooth.devices[btG87.id] = btG87
        monitor.configure(enabled: true, selectedID: BatteryDevice.keyboardID, selectedName: "MCHOSE G87 V3", lowBatteryAlertEnabled: false)
        precondition(!mouse.isEnabled && g87Keyboard.isEnabled && kbCallbacks.count == 1 && bluetooth.active,
                     "三模 G87 V3 选中时应同时启用有线/2.4G 与蓝牙同步")
        precondition(!monitor.devices.contains { $0.id == btG87.id },
                     "G87 V3-1 蓝牙条目应并入统一的 MCHOSE G87 V3 卡片，不再重复显示")
        // 1) 2.4G 连接状态
        kbCallbacks[0](.success(BatteryReading(percent: 81, charging: false, timestamp: Date(), productName: "MCHOSE G87 V3 2.4G", productID: 0x1015)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(monitor.reading?.percent == 81 && monitor.selectedDevice.kind == "键盘" &&
                     monitor.selectedDevice.source == "有线 / 2.4G / 蓝牙 · 当前：2.4G")
        // 2) 切换到蓝牙模式（即使 2.4G 上次读数仍在或刚报错，也应干净显示蓝牙实时电量）
        bluetooth.devices[btG87.id]?.connection = .connected
        bluetooth.devices[btG87.id]?.reading = BatteryReading(percent: 80, charging: false, timestamp: Date(), productName: "G87 V3-1", productID: 0xEFFF)
        bluetooth.onChange?()
        precondition(monitor.selectedDevice.connection == .connected && monitor.reading?.percent == 80 &&
                     monitor.selectedDevice.message == nil &&
                     monitor.selectedDevice.source == "有线 / 2.4G / 蓝牙 · 当前：蓝牙")
        // 3) 蓝牙断开时应自动触发一次有线 / 2.4G 探测，无需等待 1 小时周期
        let kbCountBeforeDisconnect = kbCallbacks.count
        bluetooth.devices[btG87.id]?.connection = .disconnected
        bluetooth.onChange?()
        precondition(kbCallbacks.count == kbCountBeforeDisconnect + 1,
                     "G87 V3 蓝牙断开时应自动探测有线 / 2.4G")
        // 4) 切换到有线模式并充电
        kbCallbacks.last?(.success(BatteryReading(percent: 85, charging: true, timestamp: Date(), productName: "MCHOSE G87 V3", productID: 0x2029)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(monitor.reading?.percent == 85 && monitor.reading?.charging == true &&
                     monitor.selectedDevice.source == "有线 / 2.4G / 蓝牙 · 当前：有线")
        // 5) 历史配置中曾选中 bt:d0f9ae6407af（G87 V3-1）时，无缝映射到统一卡片
        monitor.configure(enabled: true, selectedID: btG87.id, selectedName: "G87 V3-1", lowBatteryAlertEnabled: false)
        precondition(monitor.effectiveSelectedID == BatteryDevice.keyboardID && monitor.selectedDevice.id == BatteryDevice.keyboardID)
        bluetooth.devices.removeValue(forKey: btG87.id)

        // 验证 MCHOSE A5 Pro Max 鼠标三模统一（有线 / 2.4G / 蓝牙 MCHOSE A5 5.0）与去重。
        let btA5 = BatteryDevice(
            id: "bt:de27d02c248a",
            name: "MCHOSE A5 5.0",
            kind: "鼠标",
            connection: .connected,
            reading: BatteryReading(percent: 76, charging: false, timestamp: Date(), productName: "MCHOSE A5 5.0", productID: 0)
        )
        bluetooth.devices[btA5.id] = btA5
        precondition(!monitor.devices.contains { $0.id == btA5.id },
                     "MCHOSE A5 5.0 蓝牙条目应并入统一的 MCHOSE A5 Pro Max 卡片")
        let unifiedMouseBT = monitor.devices.first { $0.id == BatteryDevice.mouseID }!
        precondition(unifiedMouseBT.connection == .connected && unifiedMouseBT.reading?.percent == 76 &&
                     unifiedMouseBT.source == "有线 / 2.4G / 蓝牙 · 当前：蓝牙")
        monitor.configure(enabled: false, selectedID: btA5.id, selectedName: "MCHOSE A5 5.0", lowBatteryAlertEnabled: false)
        precondition(monitor.effectiveSelectedID == BatteryDevice.mouseID && monitor.selectedDevice.id == BatteryDevice.mouseID)
        bluetooth.devices.removeValue(forKey: btA5.id)

        // 验证通用单设备去重（以后任意设备只显示一种）：
        // 1) bt: + gc: 同一手柄合并为单张卡片；2) bt: + ble: 合并；3) 多通道/双协议槽位合并；4) 同时在线同名不同设备仍保持隔离。
        let nowCons = Date()
        let rawConsolidated: [BatteryDevice] = [
            BatteryDevice(id: "bt:111111111111", name: "StadiaZHGY-1c91", kind: "手柄", connection: .connected),
            BatteryDevice(id: "gc:uuid-stadia", name: "Stadia Controller", kind: "手柄", connection: .connected,
                          reading: BatteryReading(percent: 62, charging: false, timestamp: nowCons, productName: "Stadia Controller", productID: 0)),
            BatteryDevice(id: "bt:222222222222", name: "Keychron K2-1", kind: "键盘", connection: .disconnected,
                          reading: BatteryReading(percent: 50, charging: false, timestamp: nowCons.addingTimeInterval(-300), productName: "Keychron K2-1", productID: 0)),
            BatteryDevice(id: "bt:222222222223", name: "Keychron K2-2", kind: "键盘", connection: .connected,
                          reading: BatteryReading(percent: 48, charging: false, timestamp: nowCons, productName: "Keychron K2-2", productID: 0)),
            BatteryDevice(id: "bt:333333333333", name: "Logi M3 3.0", kind: "鼠标", connection: .disconnected),
            BatteryDevice(id: "bt:333333333334", name: "Logi M3 5.0", kind: "鼠标", connection: .connected,
                          reading: BatteryReading(percent: 90, charging: false, timestamp: nowCons, productName: "Logi M3 5.0", productID: 0)),
            BatteryDevice(id: "ble:uuid-logi-m3", name: "Logi M3 5.0", kind: "鼠标", connection: .disconnected),
            BatteryDevice(id: "bt:444444444441", name: "同名设备", kind: "蓝牙设备", connection: .connected,
                          reading: BatteryReading(percent: 38, charging: false, timestamp: nowCons, productName: "同名设备", productID: 0)),
            BatteryDevice(id: "bt:444444444442", name: "同名设备", kind: "蓝牙设备", connection: .connected)
        ]
        let consolidated = BatteryDevice.consolidate(rawConsolidated)
        precondition(consolidated.devices.count == 5, "合并后应为：1 个手柄 + 1 个 K2 + 1 个 M3 + 2 个同时在线同名设备")
        let mergedStadia = consolidated.devices.first { $0.id == "bt:111111111111" }!
        precondition(mergedStadia.reading?.percent == 62 && consolidated.aliasMap["gc:uuid-stadia"] == "bt:111111111111",
                     "同一手柄的蓝牙与 GameController 条目应合并")
        let mergedK2 = consolidated.devices.first { $0.id == "bt:222222222223" }!
        precondition(mergedK2.connection == .connected && mergedK2.reading?.percent == 48 &&
                     consolidated.aliasMap["bt:222222222222"] == "bt:222222222223",
                     "同一键盘的多通道蓝牙（-1/-2）应合并为单张卡片")
        let mergedM3 = consolidated.devices.first { $0.id == "bt:333333333334" }!
        precondition(mergedM3.reading?.percent == 90 &&
                     consolidated.aliasMap["bt:333333333333"] == "bt:333333333334" &&
                     consolidated.aliasMap["ble:uuid-logi-m3"] == "bt:333333333334",
                     "同一鼠标的 3.0/5.0/BLE 条目应合并为单张卡片")
        precondition(consolidated.devices.filter { $0.name == "同名设备" }.count == 2,
                     "同时在线的两台同名物理设备必须保持隔离")

        monitor.configure(enabled: true, selectedID: headphones.id, selectedName: headphones.name)
        precondition(!mouse.isEnabled && !g87Keyboard.isEnabled && bluetooth.active && monitor.reading?.percent == 65)
        callbacks[0](.success(BatteryReading(percent: 99, charging: false, timestamp: Date(), productName: "MCHOSE", productID: 1)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(monitor.reading?.percent == 65, "切换后的迟到鼠标回调不能覆盖耳机读数")
        monitor.configure(enabled: true, selectedID: keyboard.id, selectedName: keyboard.name)
        precondition(monitor.reading?.percent == 0 && monitor.statusText.contains("Magic Keyboard"))
        monitor.configure(enabled: true, selectedID: controller.id, selectedName: controller.name)
        precondition(monitor.reading == nil && !monitor.isStale, "无读数设备必须显示未知，不能沿用前一设备")
        monitor.configure(enabled: true, selectedID: headphones.id, selectedName: headphones.name)
        bluetooth.devices[headphones.id]?.connection = .disconnected
        precondition(monitor.isStale && monitor.statusText.contains("上次读数"))
        bluetooth.devices[headphones.id]?.connection = .connected
        monitor.configure(enabled: true, selectedID: "ble:absent", selectedName: "已记住的键盘")
        precondition(monitor.selectedDevice.name == "已记住的键盘" && monitor.reading == nil)
        monitor.refresh()
        precondition(bluetooth.refreshes == 1 && callbacks.count == 1)
        monitor.setEnabled(false)
        precondition(!bluetooth.active && !mouse.isEnabled)
        monitor.setBrowsing(true)
        precondition(bluetooth.active && mouse.isEnabled)
        callbacks.last?(.failure(.noDevice))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        monitor.setBrowsing(false)
        precondition(!bluetooth.active && !mouse.isEnabled)

        var prefs = try JSONDecoder().decode(Preferences.self, from: Data(#"{"showMouseBattery":true,"intervalMinutes":90}"#.utf8))
        precondition(prefs.showMouseBattery && prefs.batteryDeviceID == nil && prefs.intervalMinutes == 90 && prefs.lowBatteryAlertEnabled,
                     "旧配置迁移后默认开启全设备低电量通知")
        prefs.batteryDeviceID = headphones.id
        prefs.batteryDeviceName = headphones.name
        prefs.lowBatteryAlertEnabled = false
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        precondition(restored.batteryDeviceID == headphones.id && restored.batteryDeviceName == headphones.name && !restored.lowBatteryAlertEnabled)

        // 验证低电量追踪器：≤30% 触发、临界抖动防刷屏、充电/离线/过期过滤、回升重新武装。
        var tracker = LowBatteryAlertTracker()
        let now = Date()
        let okMouse = BatteryDevice(id: BatteryDevice.mouseID, name: "MCHOSE A5 Pro Max", kind: "鼠标",
                                    connection: .connected,
                                    reading: BatteryReading(percent: 31, charging: false, timestamp: now, productName: "MCHOSE", productID: 1))
        let chargingLow = BatteryDevice(id: "bt:charging", name: "充电中键盘", kind: "键盘",
                                        connection: .connected,
                                        reading: BatteryReading(percent: 20, charging: true, timestamp: now, productName: "充电中键盘", productID: 0))
        let disconnectedLow = BatteryDevice(id: "bt:offline", name: "离线耳机", kind: "耳机",
                                            connection: .disconnected,
                                            reading: BatteryReading(percent: 15, charging: false, timestamp: now, productName: "离线耳机", productID: 0))
        let staleLow = BatteryDevice(id: "bt:stale", name: "过期读数手柄", kind: "手柄",
                                     connection: .connected,
                                     reading: BatteryReading(percent: 10, charging: false, timestamp: now, productName: "过期读数手柄", productID: 0),
                                     message: "保留上次读数")
        precondition(tracker.evaluate(devices: [okMouse, chargingLow, disconnectedLow, staleLow]).isEmpty)

        var lowPods = BatteryDevice(id: "bt:pods", name: "AirPods Pro", kind: "耳机",
                                    connection: .connected,
                                    reading: BatteryReading(percent: 30, charging: false, timestamp: now, productName: "AirPods Pro", productID: 0),
                                    components: ["左耳 72%", "右耳 30%", "充电盒 90%"])
        let firstAlerts = tracker.evaluate(devices: [lowPods])
        precondition(firstAlerts.count == 1 && firstAlerts[0].percent == 30 && firstAlerts[0].notificationBody.contains("右耳 30%"))
        // 保持 30% 或在 31% 附近抖动不重复通知。
        precondition(tracker.evaluate(devices: [lowPods]).isEmpty)
        lowPods.reading = BatteryReading(percent: 31, charging: false, timestamp: now, productName: "AirPods Pro", productID: 0)
        precondition(tracker.evaluate(devices: [lowPods]).isEmpty)
        lowPods.reading = BatteryReading(percent: 30, charging: false, timestamp: now, productName: "AirPods Pro", productID: 0)
        precondition(tracker.evaluate(devices: [lowPods]).isEmpty, "临界值抖动不应重复提醒")
        // 回升至 35% 后重新武装，再次降至 28% 应重新提醒。
        lowPods.reading = BatteryReading(percent: 35, charging: false, timestamp: now, productName: "AirPods Pro", productID: 0)
        precondition(tracker.evaluate(devices: [lowPods]).isEmpty)
        lowPods.reading = BatteryReading(percent: 28, charging: false, timestamp: now, productName: "AirPods Pro", productID: 0)
        let rearmedAlerts = tracker.evaluate(devices: [lowPods])
        precondition(rearmedAlerts.count == 1 && rearmedAlerts[0].percent == 28)
        // 原本充电中的设备拔掉充电线后仍 ≤30%，应触发提醒。
        var unplugged = chargingLow
        unplugged.reading = BatteryReading(percent: 22, charging: false, timestamp: now, productName: "充电中键盘", productID: 0)
        let unpluggedAlerts = tracker.evaluate(devices: [unplugged])
        precondition(unpluggedAlerts.count == 1 && unpluggedAlerts[0].deviceID == "bt:charging")

        // 验证全设备监控：即使菜单栏只选了鼠标（或隐藏托盘电量），非选中的蓝牙设备和鼠标降到 ≤30% 都会通知。
        var receivedAlerts: [[LowBatteryAlert]] = []
        monitor.onLowBatteryAlerts = { receivedAlerts.append($0) }
        monitor.configure(enabled: false, selectedID: BatteryDevice.mouseID, selectedName: "MCHOSE A5 Pro Max",
                          lowBatteryAlertEnabled: true)
        precondition(mouse.isEnabled && bluetooth.active, "开启全设备低电量通知时，鼠标和蓝牙都应持续监控")
        // Magic Keyboard 处于 0%（非选中设备），开启时即触发一次提醒。
        precondition(receivedAlerts.flatMap { $0 }.contains { $0.deviceID == keyboard.id && $0.percent == 0 },
                     "未选中的已连接蓝牙设备 ≤30% 时必须触发通知")
        // AirPods Pro（非选中设备）降至 28% 时触发提醒。
        bluetooth.devices[headphones.id]?.reading = BatteryReading(percent: 28, charging: false, timestamp: now, productName: headphones.name, productID: 0)
        bluetooth.onChange?()
        precondition(receivedAlerts.last?.contains { $0.deviceID == headphones.id && $0.percent == 28 } == true,
                     "菜单栏选中鼠标时，蓝牙耳机降至 ≤30% 也必须通知")
        // 切换菜单栏显示 AirPods Pro，同时 MCHOSE 鼠标降至 25% 时也必须通知。
        monitor.configure(enabled: true, selectedID: headphones.id, selectedName: headphones.name,
                          lowBatteryAlertEnabled: true)
        precondition(mouse.isEnabled && bluetooth.active)
        callbacks.last?(.success(BatteryReading(percent: 25, charging: false, timestamp: now, productName: "MCHOSE A5 Pro Max", productID: 0xF013)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(receivedAlerts.last?.contains { $0.deviceID == BatteryDevice.mouseID && $0.percent == 25 } == true,
                     "菜单栏选中蓝牙设备时，鼠标降至 ≤30% 也必须通知")
        // 关闭低电量通知和菜单栏显示后，后台服务全部停止。
        monitor.configure(enabled: false, selectedID: headphones.id, selectedName: headphones.name,
                          lowBatteryAlertEnabled: false)
        precondition(!mouse.isEnabled && !bluetooth.active)
        monitor.onLowBatteryAlerts = nil
        bluetooth.devices[headphones.id] = headphones

        // 通过真实 AppKit 按钮验证选择、连接和开关，同时导出面板预览。
        var selected: String?
        let panel = BatteryDevicesWindowController(monitor: monitor, selectDevice: { device in
            selected = device.id
            monitor.configure(enabled: true, selectedID: device.id, selectedName: device.name)
        }, toggleEnabled: { monitor.setEnabled(!monitor.isEnabled) },
           toggleLowBatteryAlert: { monitor.setLowBatteryAlertEnabled(!monitor.lowBatteryAlertEnabled) })
        monitor.onChange = { panel.update() }
        monitor.configure(enabled: false, selectedID: headphones.id, selectedName: headphones.name,
                          lowBatteryAlertEnabled: true)
        panel.show()
        let window = app.windows.first { $0.title == "LuckyPet · 设备与电量" }!
        window.setContentSize(NSSize(width: 620, height: 740))
        window.contentView!.layoutSubtreeIfNeeded()
        let lowAlertToggle = descendants(window.contentView!).compactMap { $0 as? NSButton }.first {
            $0.title == "所有已连接设备电量 ≤30% 时通知"
        }!
        precondition(lowAlertToggle.state == .on)
        lowAlertToggle.performClick(nil)
        precondition(!monitor.lowBatteryAlertEnabled && lowAlertToggle.state == .off)
        let keyboardSelect = descendants(window.contentView!).compactMap { $0 as? NSButton }.first {
            $0.title == "显示电量" && $0.identifier?.rawValue == keyboard.id
        }!
        keyboardSelect.performClick(nil)
        precondition(selected == keyboard.id && monitor.isEnabled && monitor.reading?.percent == 0)
        let controllerConnect = descendants(window.contentView!).compactMap { $0 as? NSButton }.first {
            $0.title == "连接" && $0.identifier?.rawValue == controller.id
        }!
        controllerConnect.performClick(nil)
        precondition(bluetooth.connectedID == controller.id && bluetooth.devices[controller.id]?.connection == .connecting)
        let toggle = descendants(window.contentView!).compactMap { $0 as? NSButton }.first {
            $0.title == "菜单栏显示设备电量"
        }!
        toggle.performClick(nil)
        precondition(!monitor.isEnabled && bluetooth.active, "浏览面板期间关闭托盘仍能管理设备")
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            window.contentView!.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let view = window.contentView!
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("devices-\(appearance.rawValue).png"))
        }
        window.performClose(nil)
        precondition(!bluetooth.active && !mouse.isEnabled)
        monitor.onChange = nil
        let report: [String: Any] = ["passed": true, "checks": [
            "左右耳及充电盒分别显示", "0%有效与无效数据拒绝", "HID 比例字段与手柄字段识别", "IOKit 配件电源（BLE 键盘）合并与防护",
            "MCHOSE A5 与 G87 V3 三模统一、通用单设备去重与 QHW 协议读写",
            "同名设备地址隔离", "断连设备不采信缓存电量",
            "只显示充电盒不冒充耳机电量", "切换设备与迟到回调隔离", "上次读数标识", "缺席设备记忆",
            "旧配置迁移与设备选择持久化", "全设备低电量通知与滞回防刷屏", "专用鼠标不开启蓝牙", "关闭与浏览生命周期", "真实按钮选择连接开关", "明暗面板预览"
        ]]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("tests.json"))
        print(String(data: data, encoding: .utf8)!)
    }

    @MainActor
    static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
