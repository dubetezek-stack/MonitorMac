import Foundation
import IOKit

final class ThermalMonitor {
    // Exact 80-byte C ABI struct for AppleSMC user-client selector 2
    private struct SMCParam {
        var key: UInt32 = 0
        var vers_major: UInt8 = 0
        var vers_minor: UInt8 = 0
        var vers_build: UInt8 = 0
        var vers_reserved: UInt8 = 0
        var vers_release: UInt16 = 0
        var pLimit_version: UInt16 = 0
        var pLimit_length: UInt16 = 0
        var pad0: UInt16 = 0
        var pLimit_cpu: UInt32 = 0
        var pLimit_gpu: UInt32 = 0
        var pLimit_mem: UInt32 = 0
        var keyInfo_size: UInt32 = 0
        var keyInfo_type: UInt32 = 0
        var keyInfo_attr: UInt8 = 0
        var pad1: UInt8 = 0
        var pad2: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var pad3: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    private struct CachedKey {
        let name: String
        let key: UInt32
        let size: UInt32
        let type: UInt32
    }

    private struct FanKeySet {
        let index: Int
        let actual: CachedKey
        let minKey: CachedKey?
        let maxKey: CachedKey?
    }

    private let lock = NSLock()
    private var smcConn: io_connect_t = 0
    private var smcReady = false

    private var cpuKeys: [CachedKey] = []
    private var gpuKeys: [CachedKey] = []
    private var socKeys: [CachedKey] = []
    private var ssdKeys: [CachedKey] = []
    private var batteryKeys: [CachedKey] = []
    private var chassisKeys: [CachedKey] = []
    private var fanSets: [FanKeySet] = []
    private var sysPowerKey: CachedKey?
    private var cpuRailKey1: CachedKey?
    private var cpuRailKey2: CachedKey?
    private var lastSlowSensorRead: TimeInterval = 0
    private var cachedSSD: (avg: Double?, peak: Double?) = (nil, nil)
    private var cachedBat: (avg: Double?, peak: Double?) = (nil, nil)
    private var cachedChassis: (avg: Double?, peak: Double?) = (nil, nil)

    // IOHID fallback symbols
    private typealias IOHIDCreateFunc = @convention(c) (CFAllocator?) -> OpaquePointer?
    private typealias IOHIDSetMatchingFunc = @convention(c) (OpaquePointer?, CFDictionary?) -> Void
    private typealias IOHIDCopyServicesFunc = @convention(c) (OpaquePointer?) -> CFArray?
    private typealias IOHIDCopyPropFunc = @convention(c) (OpaquePointer?, CFString) -> CFTypeRef?
    private typealias IOHIDCopyEventFunc = @convention(c) (OpaquePointer?, Int64, Int32, Int64) -> OpaquePointer?
    private typealias IOHIDGetFloatFunc = @convention(c) (OpaquePointer?, Int32) -> Double

    private var hidHandle: UnsafeMutableRawPointer?
    private var hidClient: OpaquePointer?
    private var hidCopyServices: IOHIDCopyServicesFunc?
    private var hidCopyProp: IOHIDCopyPropFunc?
    private var hidCopyEvent: IOHIDCopyEventFunc?
    private var hidGetFloat: IOHIDGetFloatFunc?

    private static let typeFlt = fourCC("flt ")
    private static let typeSp78 = fourCC("sp78")
    private static let typeUi8 = fourCC("ui8 ")
    private static let typeFpe2 = fourCC("fpe2")

    init() {
        assert(MemoryLayout<SMCParam>.stride == 80, "SMCParam must be exactly 80 bytes")
        openSMC()
        if cpuKeys.isEmpty && gpuKeys.isEmpty {
            setupIOHIDFallback()
        }
    }

    deinit {
        if smcConn != 0 {
            IOServiceClose(smcConn)
            smcConn = 0
        }
        if let handle = hidHandle {
            dlclose(handle)
        }
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for b in s.utf8 { r = (r << 8) | UInt32(b) }
        return r
    }

    private static func fromFourCC(_ v: UInt32) -> String {
        let bytes = [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }

    private func callSMC(_ input: inout SMCParam) -> SMCParam? {
        guard smcConn != 0 else { return nil }
        var output = SMCParam()
        var size = MemoryLayout<SMCParam>.stride
        let kr = IOConnectCallStructMethod(smcConn, 2, &input, size, &output, &size)
        return kr == KERN_SUCCESS ? output : nil
    }

    private func fetchKeyInfo(_ name: String) -> CachedKey? {
        let code = Self.fourCC(name)
        var inp = SMCParam()
        inp.key = code
        inp.data8 = 9 // kSMCGetKeyInfo
        guard let out = callSMC(&inp), out.keyInfo_size > 0 else { return nil }
        return CachedKey(name: name, key: code, size: out.keyInfo_size, type: out.keyInfo_type)
    }

    private func readFloat(_ ck: CachedKey) -> Double? {
        var inp = SMCParam()
        inp.key = ck.key
        inp.keyInfo_size = ck.size
        inp.data8 = 5 // kSMCReadKey
        guard let out = callSMC(&inp) else { return nil }
        let b = withUnsafeBytes(of: out.bytes) { Array($0) }

        if ck.type == Self.typeFlt && ck.size == 4 {
            let val = b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
            guard val.isFinite else { return nil }
            return Double(val)
        } else if ck.type == Self.typeSp78 && ck.size == 2 {
            let raw = Int16(bitPattern: (UInt16(b[0]) << 8) | UInt16(b[1]))
            return Double(raw) / 256.0
        } else if ck.type == Self.typeFpe2 && ck.size == 2 {
            let raw = (UInt16(b[0]) << 8) | UInt16(b[1])
            return Double(raw) / 4.0
        } else if ck.type == Self.typeUi8 && ck.size >= 1 {
            return Double(b[0])
        }
        return nil
    }

    private func isValidTemp(_ v: Double?) -> Bool {
        guard let val = v, val.isFinite else { return false }
        return val >= 15.0 && val <= 120.0
    }

    private func openSMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return }
        self.smcConn = conn
        self.smcReady = true

        // Enumerate all SMC keys once and cache valid temperature/fan keys
        guard let countKey = fetchKeyInfo("#KEY") else { return }
        var inp = SMCParam()
        inp.key = countKey.key
        inp.keyInfo_size = countKey.size
        inp.data8 = 5
        guard let out = callSMC(&inp) else { return }
        let b = withUnsafeBytes(of: out.bytes) { Array($0) }
        guard b.count >= 4 else { return }
        let totalKeys = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])

        var fallbackNandKeys: [CachedKey] = []

        for idx in 0..<min(totalKeys, 6000) {
            var kInp = SMCParam()
            kInp.data8 = 8 // kSMCGetKeyFromIndex
            kInp.data32 = idx
            guard let kOut = callSMC(&kInp) else { continue }
            let name = Self.fromFourCC(kOut.key)
            guard name.hasPrefix("T") else { continue }

            let prefix = String(name.prefix(2))
            guard ["Tp", "Tg", "Tm", "TH", "TN", "TB", "Ts"].contains(prefix) else { continue }
            guard let ck = fetchKeyInfo(name) else { continue }
            guard isValidTemp(readFloat(ck)) else { continue }

            switch prefix {
            case "Tp": cpuKeys.append(ck)
            case "Tg": gpuKeys.append(ck)
            case "Tm": socKeys.append(ck)
            case "TH": ssdKeys.append(ck)
            case "TN": fallbackNandKeys.append(ck)
            case "TB": batteryKeys.append(ck)
            case "Ts": chassisKeys.append(ck)
            default: break
            }
        }

        if ssdKeys.isEmpty && !fallbackNandKeys.isEmpty {
            ssdKeys = fallbackNandKeys
        }

        // Cap SMC key counts evenly to slash kernel SMC trap overhead while keeping accurate averages
        cpuKeys = Self.downsampleKeys(cpuKeys, maxCount: 6)
        gpuKeys = Self.downsampleKeys(gpuKeys, maxCount: 6)
        socKeys = Self.downsampleKeys(socKeys, maxCount: 3)
        ssdKeys = Self.downsampleKeys(ssdKeys, maxCount: 2)
        batteryKeys = Self.downsampleKeys(batteryKeys, maxCount: 2)
        chassisKeys = Self.downsampleKeys(chassisKeys, maxCount: 3)

        // Cache power rails (zero-sudo SMC readings on Apple Silicon)
        if let pstr = fetchKeyInfo("PSTR"), let v = readFloat(pstr), v.isFinite, v >= 0.1, v <= 400.0 {
            sysPowerKey = pstr
        }
        if let ppmc = fetchKeyInfo("PPMC"), let v = readFloat(ppmc), v.isFinite, v >= 0.05, v <= 200.0 {
            cpuRailKey1 = ppmc
        }
        if let ppsc = fetchKeyInfo("PPSC"), let v = readFloat(ppsc), v.isFinite, v >= 0.05, v <= 200.0 {
            cpuRailKey2 = ppsc
        }

        // Cache fans
        if let fNumKey = fetchKeyInfo("FNum"), let fCount = readFloat(fNumKey), fCount > 0 {
            let count = min(Int(fCount.rounded()), 6)
            for i in 0..<count {
                if let ac = fetchKeyInfo("F\(i)Ac") {
                    let mn = fetchKeyInfo("F\(i)Mn")
                    let mx = fetchKeyInfo("F\(i)Mx")
                    fanSets.append(FanKeySet(index: i, actual: ac, minKey: mn, maxKey: mx))
                }
            }
        }
    }

    private func setupIOHIDFallback() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return }
        guard
            let createSym = dlsym(handle, "IOHIDEventSystemClientCreate"),
            let setMatchSym = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
            let copySvcSym = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
            let copyPropSym = dlsym(handle, "IOHIDServiceClientCopyProperty"),
            let copyEvtSym = dlsym(handle, "IOHIDServiceClientCopyEvent"),
            let getFltSym = dlsym(handle, "IOHIDEventGetFloatValue")
        else {
            dlclose(handle)
            return
        }

        let create = unsafeBitCast(createSym, to: IOHIDCreateFunc.self)
        let setMatching = unsafeBitCast(setMatchSym, to: IOHIDSetMatchingFunc.self)
        guard let client = create(kCFAllocatorDefault) else {
            dlclose(handle)
            return
        }

        let matching: NSDictionary = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
        setMatching(client, matching)

        self.hidHandle = handle
        self.hidClient = client
        self.hidCopyServices = unsafeBitCast(copySvcSym, to: IOHIDCopyServicesFunc.self)
        self.hidCopyProp = unsafeBitCast(copyPropSym, to: IOHIDCopyPropFunc.self)
        self.hidCopyEvent = unsafeBitCast(copyEvtSym, to: IOHIDCopyEventFunc.self)
        self.hidGetFloat = unsafeBitCast(getFltSym, to: IOHIDGetFloatFunc.self)
    }

    private static func downsampleKeys(_ keys: [CachedKey], maxCount: Int) -> [CachedKey] {
        guard keys.count > maxCount, maxCount > 0 else { return keys }
        if maxCount == 1 { return [keys[keys.count / 2]] }
        var out: [CachedKey] = []
        out.reserveCapacity(maxCount)
        let last = keys.count - 1
        for i in 0..<maxCount {
            let idx = (i * last) / (maxCount - 1)
            out.append(keys[idx])
        }
        return out
    }

    private func statsForKeys(_ keys: [CachedKey]) -> (avg: Double?, peak: Double?) {
        var values: [Double] = []
        values.reserveCapacity(keys.count)
        for ck in keys {
            if let v = readFloat(ck), isValidTemp(v) {
                values.append(v)
            }
        }
        guard !values.isEmpty else { return (nil, nil) }
        let avg = values.reduce(0, +) / Double(values.count)
        let peak = values.max()
        return (avg, peak)
    }

    private func sampleIOHIDFallback() -> ThermalSnapshot {
        var snap = ThermalSnapshot(thermalStateLevel: ProcessInfo.processInfo.thermalState.rawValue, source: "IOHID")
        guard
            let client = hidClient,
            let copyServices = hidCopyServices,
            let copyProp = hidCopyProp,
            let copyEvent = hidCopyEvent,
            let getFloat = hidGetFloat,
            let services = copyServices(client) as? [AnyObject]
        else {
            return snap
        }

        var cpuVals: [Double] = []
        var nandVals: [Double] = []
        var batVals: [Double] = []

        for svc in services {
            let svcPtr = OpaquePointer(Unmanaged.passUnretained(svc).toOpaque())
            let name = (copyProp(svcPtr, "Product" as CFString) as? String) ?? ""
            guard let evt = copyEvent(svcPtr, 15, 0, 0) else { continue }
            let temp = getFloat(evt, 15 << 16)
            guard temp.isFinite, temp >= 10.0, temp <= 125.0 else { continue }

            let lower = name.lowercased()
            if lower.contains("tdie") || lower.contains("cpu") {
                cpuVals.append(temp)
            } else if lower.contains("nand") || lower.contains("ssd") {
                nandVals.append(temp)
            } else if lower.contains("battery") {
                batVals.append(temp)
            }
        }

        if !cpuVals.isEmpty {
            snap.cpuTempC = cpuVals.reduce(0, +) / Double(cpuVals.count)
            snap.cpuPeakTempC = cpuVals.max()
        }
        if !nandVals.isEmpty {
            snap.ssdTempC = nandVals.reduce(0, +) / Double(nandVals.count)
        }
        if !batVals.isEmpty {
            snap.batteryTempC = batVals.reduce(0, +) / Double(batVals.count)
        }
        return snap
    }

    func sample() -> ThermalSnapshot {
        lock.lock()
        defer { lock.unlock() }

        let thermalState = ProcessInfo.processInfo.thermalState.rawValue

        if smcReady && (!cpuKeys.isEmpty || !gpuKeys.isEmpty || !fanSets.isEmpty) {
            let now = ProcessInfo.processInfo.systemUptime
            let cpu = statsForKeys(cpuKeys)
            let gpu = statsForKeys(gpuKeys)
            let soc = statsForKeys(socKeys)
            if lastSlowSensorRead == 0 || (now - lastSlowSensorRead) >= 3.0 {
                lastSlowSensorRead = now
                cachedSSD = statsForKeys(ssdKeys)
                cachedBat = statsForKeys(batteryKeys)
                cachedChassis = statsForKeys(chassisKeys)
            }
            let ssd = cachedSSD
            let bat = cachedBat
            let chassis = cachedChassis

            var fans: [FanMetric] = []
            for fs in fanSets {
                let rpm = max(readFloat(fs.actual) ?? 0, 0)
                let minRPM = max(fs.minKey.flatMap { readFloat($0) } ?? 0, 0)
                let maxRPM = max(fs.maxKey.flatMap { readFloat($0) } ?? 6000, minRPM + 1)
                fans.append(FanMetric(
                    id: fs.index,
                    name: "Ventoinha \(fs.index + 1)",
                    rpm: rpm,
                    minRPM: minRPM,
                    maxRPM: maxRPM
                ))
            }

            let sysW: Double? = sysPowerKey.flatMap { readFloat($0) }.flatMap { ($0.isFinite && $0 >= 0 && $0 <= 400) ? $0 : nil }
            let rail1: Double? = cpuRailKey1.flatMap { readFloat($0) }.flatMap { ($0.isFinite && $0 >= 0 && $0 <= 200) ? $0 : nil }
            let rail2: Double? = cpuRailKey2.flatMap { readFloat($0) }.flatMap { ($0.isFinite && $0 >= 0 && $0 <= 200) ? $0 : nil }
            let smcCpuW: Double? = (rail1 != nil || rail2 != nil) ? ((rail1 ?? 0) + (rail2 ?? 0)) : nil

            return ThermalSnapshot(
                cpuTempC: cpu.avg,
                cpuPeakTempC: cpu.peak,
                gpuTempC: gpu.avg,
                gpuPeakTempC: gpu.peak,
                socTempC: soc.avg,
                ssdTempC: ssd.avg,
                batteryTempC: bat.avg,
                chassisTempC: chassis.avg,
                systemPowerW: sysW,
                smcCpuPowerW: smcCpuW,
                fans: fans,
                thermalStateLevel: thermalState,
                source: "AppleSMC"
            )
        }

        return sampleIOHIDFallback()
    }
}
