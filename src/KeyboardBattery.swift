// MCHOSE G87 V3 有线 / 2.4G HID 电量读取。
// 协议依据 MCHOSE 官方 CZ SDK（QhwSDK.getBattery，命令 0x0904，usagePage 0xFF80 / usage 0x0001，Report ID 0x4D）。
import Foundation
import IOKit.hid

struct MCHOSEKeyboardInterface {
    let device: IOHIDDevice
    let productName: String
    let productID: Int
    let usagePage: Int
    let usage: Int

    var isWired: Bool { productID == MCHOSEKeyboardBatteryService.wiredProductID }

    var transportLabel: String {
        switch productID {
        case MCHOSEKeyboardBatteryService.wiredProductID: return "有线"
        case MCHOSEKeyboardBatteryService.receiverProductID: return "2.4G 接收器"
        default: return "USB / 2.4G"
        }
    }

    var pidLabel: String {
        String(format: "0x%04X", productID)
    }
}

/// MCHOSE G87 V3 QHW HID 协议：
/// - VID 0x3837：有线 PID 0x2029，2.4G 接收器 PID 0x1015（产品名 "MCHOSE G87 V3 2.4G"）。
/// - 厂商 HID 集合：usagePage 0xFF80 / usage 0x0001，64 字节 Output/Input Report（Report ID 0x4D）。
/// - 请求：[0x4D, 0x01, 0x03, 0x00, 0x04, 0x09, 0x00, seq, xor(bytes[2...7]), 0...]
/// - 应答：[0x4D, 0x01, 0x03, 0x02, 0x04, 0x09, 0x00, seq, chargeState, percent, xor(bytes[2...9]), ...]
///   chargeState：0 = 使用电池，1 = 充电中，2 = 已充满。
final class MCHOSEKeyboardBatteryService {

    static let vendorID = 0x3837
    static let wiredProductID = 0x2029
    static let receiverProductID = 0x1015
    static let vendorUsagePage = 0xFF80
    static let vendorUsage = 0x0001
    static let reportID: UInt8 = 0x4D
    static let reportLength = 64
    static let debugEnabled = CommandLine.arguments.contains("--debug")

    private let queue = DispatchQueue(label: "com.jiean.luckypet.keyboard-battery")
    private var sequence: UInt8 = 0

    static func batteryRequest(sequence: UInt8) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: reportLength)
        let header: [UInt8] = [reportID, 0x01, 0x03, 0x00, 0x04, 0x09, 0x00, sequence]
        for (index, byte) in header.enumerated() {
            packet[index] = byte
        }
        packet[8] = header[2...7].reduce(0, ^)
        return packet
    }

    static func parseBatteryResponse(_ bytes: [UInt8], expectedSequence: UInt8) -> (percent: Int, charging: Bool)? {
        guard bytes.count >= 10,
              bytes[0] == reportID,
              bytes[1] == 0x01,
              bytes[2] == 0x03,
              bytes[3] >= 0x02,
              bytes[4] == 0x04,
              bytes[5] == 0x09,
              bytes[6] == 0x00,
              bytes[7] == expectedSequence else {
            return nil
        }
        if bytes.count >= 11 {
            let expectedChecksum = bytes[2...9].reduce(0, ^)
            guard bytes[10] == expectedChecksum else { return nil }
        }
        let chargeState = bytes[8]
        let percent = Int(bytes[9])
        guard chargeState <= 2, (0...100).contains(percent) else { return nil }
        return (percent: percent, charging: chargeState == 1)
    }

    static func matchesG87V3(vendorID: Int, productID: Int, usagePage: Int, usage: Int, productName: String) -> Bool {
        guard vendorID == Self.vendorID,
              usagePage == Self.vendorUsagePage,
              usage == Self.vendorUsage else {
            return false
        }
        if productID == Self.wiredProductID { return true }
        let normalized = productName.lowercased()
        if productID == Self.receiverProductID {
            return normalized.isEmpty || normalized.contains("g87")
        }
        return normalized.contains("g87 v3") || normalized.contains("g87v3")
    }

    func readBattery(completion: @escaping (Result<BatteryReading, BatteryError>) -> Void) {
        queue.async {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            let matching: [String: Any] = [
                kIOHIDVendorIDKey: Self.vendorID,
                kIOHIDPrimaryUsagePageKey: Self.vendorUsagePage,
                kIOHIDPrimaryUsageKey: Self.vendorUsage
            ]
            IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
            let openMgr = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            defer {
                if openMgr == kIOReturnSuccess {
                    IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
                }
            }

            let interfaces = self.matchedDevices(from: manager)
            guard !interfaces.isEmpty else {
                completion(.failure(.transport("未检测到 MCHOSE G87 V3（请插入 2.4G 接收器或连接数据线）")))
                return
            }

            var lastError: BatteryError = .transport("键盘无有效应答（请按一下键盘唤醒后重试）")
            for interface in interfaces {
                do {
                    let reading = try self.read(interface)
                    completion(.success(reading))
                    return
                } catch let error as BatteryError {
                    lastError = error
                } catch {
                    lastError = .transport(error.localizedDescription)
                }
            }
            completion(.failure(lastError))
        }
    }

    // MARK: - Private

    private func matchedDevices(from manager: IOHIDManager) -> [MCHOSEKeyboardInterface] {
        guard let deviceSet = IOHIDManagerCopyDevices(manager) else { return [] }
        let count = CFSetGetCount(deviceSet)
        guard count > 0 else { return [] }

        var rawPointers = [UnsafeRawPointer?](repeating: nil, count: count)
        CFSetGetValues(deviceSet, &rawPointers)

        var result: [MCHOSEKeyboardInterface] = []
        for pointer in rawPointers {
            guard let pointer else { continue }
            let device = unsafeBitCast(pointer, to: IOHIDDevice.self)
            let vendorID = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let productID = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let usagePage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue ?? 0
            let usage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
            let productName = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? ""

            guard Self.matchesG87V3(vendorID: vendorID, productID: productID,
                                    usagePage: usagePage, usage: usage, productName: productName) else {
                continue
            }
            result.append(MCHOSEKeyboardInterface(
                device: device,
                productName: productName.isEmpty ? "MCHOSE G87 V3" : productName,
                productID: productID,
                usagePage: usagePage,
                usage: usage
            ))
        }
        // 同时插着数据线与 2.4G 接收器时，优先读取有线接口。
        return result.sorted { $0.isWired && !$1.isWired }
    }

    private final class ReportContext {
        var expectedSequence: UInt8 = 0
        var parsed: (percent: Int, charging: Bool)?
    }

    private func read(_ interface: MCHOSEKeyboardInterface) throws -> BatteryReading {
        let device = interface.device
        let openStatus = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if openStatus != kIOReturnSuccess && openStatus != kIOReturnExclusiveAccess {
            throw BatteryError.transport("无法打开 G87 V3 HID 接口（IOReturn 0x\(String(format: "%08X", openStatus))），请检查「输入监控」授权")
        }

        guard let runLoop = CFRunLoopGetCurrent() else {
            if openStatus == kIOReturnSuccess {
                IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            }
            throw BatteryError.transport("无法获取当前线程 RunLoop")
        }
        let mode = CFRunLoopMode("com.jiean.luckypet.qhw.battery" as CFString)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.reportLength)
        buffer.initialize(repeating: 0, count: Self.reportLength)
        let context = ReportContext()
        let opaqueContext = Unmanaged.passUnretained(context).toOpaque()

        IOHIDDeviceScheduleWithRunLoop(device, runLoop, mode.rawValue)
        IOHIDDeviceRegisterInputReportCallback(
            device,
            buffer,
            CFIndex(Self.reportLength),
            { ctx, _, _, _, _, report, reportLength in
                guard let ctx, reportLength > 0 else { return }
                let state = Unmanaged<ReportContext>.fromOpaque(ctx).takeUnretainedValue()
                let bytes = Array(UnsafeBufferPointer(start: report, count: Int(reportLength)))
                if MCHOSEKeyboardBatteryService.debugEnabled {
                    let head = bytes.prefix(12).map { String(format: "%02X", $0) }.joined(separator: " ")
                    print("[debug][G87V3] InputReport(len=\(reportLength)) head: \(head)")
                }
                if let parsed = MCHOSEKeyboardBatteryService.parseBatteryResponse(bytes, expectedSequence: state.expectedSequence) {
                    state.parsed = parsed
                }
            },
            opaqueContext
        )

        defer {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, 0, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, mode.rawValue)
            buffer.deallocate()
            if openStatus == kIOReturnSuccess {
                IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            }
        }

        for attempt in 0..<2 {
            sequence = sequence &+ 1
            if sequence == 0 { sequence = 1 }
            let seq = sequence
            context.expectedSequence = seq
            context.parsed = nil

            let request = Self.batteryRequest(sequence: seq)
            let status = request.withUnsafeBufferPointer { ptr in
                IOHIDDeviceSetReport(
                    device,
                    kIOHIDReportTypeOutput,
                    CFIndex(Self.reportID),
                    ptr.baseAddress!,
                    CFIndex(request.count)
                )
            }
            if Self.debugEnabled {
                let head = request.prefix(10).map { String(format: "%02X", $0) }.joined(separator: " ")
                print("[debug][G87V3] SetReport(try=\(attempt), pid=\(interface.pidLabel)) → 0x\(String(format: "%08X", status)) head: \(head)")
            }
            if status != kIOReturnSuccess {
                throw BatteryError.sendFailed(status)
            }

            let deadline = Date().addingTimeInterval(0.45)
            while Date() < deadline && context.parsed == nil {
                CFRunLoopRunInMode(mode, 0.05, true)
            }
            if let parsed = context.parsed {
                return BatteryReading(
                    percent: parsed.percent,
                    charging: parsed.charging,
                    timestamp: Date(),
                    productName: interface.productName,
                    productID: interface.productID
                )
            }
        }

        throw BatteryError.transport(
            interface.isWired
                ? "有线键盘无有效应答（请重新插拔数据线或稍后重试）"
                : "2.4G 接收器已就绪，但键盘未应答（请按一下键盘唤醒后重试）"
        )
    }
}
