import Foundation
import IOKit
import Darwin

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

private struct SMCKeyInfo {
    let name: String
    let code: UInt32
    let size: UInt32
    let type: UInt32
}

private struct FanEntry {
    let index: Int
    let modeKey: SMCKeyInfo?
    let targetKey: SMCKeyInfo
    let actualKey: SMCKeyInfo?
    let minRPM: Double
    let maxRPM: Double
}

private func fourCC(_ s: String) -> UInt32 {
    var r: UInt32 = 0
    for b in s.utf8 { r = (r << 8) | UInt32(b) }
    return r
}

private func fromFourCC(_ v: UInt32) -> String {
    let bytes = [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
    return String(bytes: bytes, encoding: .ascii) ?? "????"
}

private struct HelperError: Error {
    let message: String
}

private final class SMCFanController {
    private static let typeFlt = fourCC("flt ")
    private static let typeFpe2 = fourCC("fpe2")
    private static let typeUi8 = fourCC("ui8 ")

    private var conn: io_connect_t = 0
    private var ftstKey: SMCKeyInfo?
    private var fsForceKey: SMCKeyInfo?
    private var ftstEngaged = false
    private var initialModeByFan: [Int: UInt8] = [:]
    private(set) var fans: [FanEntry] = []

    init() {
        open()
        discoverFans()
    }

    deinit {
        if conn != 0 {
            IOServiceClose(conn)
            conn = 0
        }
    }

    private func open() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return }
        defer { IOObjectRelease(svc) }
        var c: io_connect_t = 0
        if IOServiceOpen(svc, mach_task_self_, 0, &c) == KERN_SUCCESS {
            conn = c
        }
    }

    private func callWithStatus(_ inp: inout SMCParam) -> (kr: kern_return_t, out: SMCParam) {
        var out = SMCParam()
        guard conn != 0 else { return (KERN_INVALID_ADDRESS, out) }
        var sz = MemoryLayout<SMCParam>.stride
        let kr = IOConnectCallStructMethod(conn, 2, &inp, sz, &out, &sz)
        return (kr, out)
    }

    private func call(_ inp: inout SMCParam) -> SMCParam? {
        let res = callWithStatus(&inp)
        guard res.kr == KERN_SUCCESS, res.out.result == 0 else { return nil }
        return res.out
    }

    private func keyInfo(_ name: String) -> SMCKeyInfo? {
        let code = fourCC(name)
        var inp = SMCParam()
        inp.key = code
        inp.data8 = 9 // kSMCGetKeyInfo
        guard let out = call(&inp), out.keyInfo_size > 0 else { return nil }
        return SMCKeyInfo(name: name, code: code, size: out.keyInfo_size, type: out.keyInfo_type)
    }

    private func readBytes(_ info: SMCKeyInfo) -> [UInt8]? {
        var inp = SMCParam()
        inp.key = info.code
        inp.keyInfo_size = info.size
        inp.data8 = 5 // kSMCReadKey
        guard let out = call(&inp) else { return nil }
        let b = withUnsafeBytes(of: out.bytes) { Array($0) }
        return Array(b.prefix(Int(info.size)))
    }

    private func readDouble(_ info: SMCKeyInfo) -> Double? {
        guard let b = readBytes(info) else { return nil }
        if info.type == Self.typeFlt && info.size == 4 {
            let f = b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
            return f.isFinite ? Double(f) : nil
        } else if info.type == Self.typeFpe2 && info.size == 2 {
            let raw = (UInt16(b[0]) << 8) | UInt16(b[1])
            return Double(raw) / 4.0
        } else if info.type == Self.typeUi8 && info.size >= 1 {
            return Double(b[0])
        } else if info.size >= 1 {
            return Double(b[Int(info.size) - 1])
        }
        return nil
    }

    private func writeBytesDetailed(_ info: SMCKeyInfo, data: [UInt8]) -> (ok: Bool, kr: kern_return_t, result: UInt8) {
        guard data.count == Int(info.size) && data.count <= 32 else {
            return (false, KERN_INVALID_ARGUMENT, 0xFF)
        }
        var inp = SMCParam()
        inp.key = info.code
        inp.keyInfo_size = info.size
        inp.data8 = 6 // kSMCWriteKey
        withUnsafeMutableBytes(of: &inp.bytes) { raw in
            for i in 0..<data.count {
                raw[i] = data[i]
            }
        }
        let res = callWithStatus(&inp)
        return (res.kr == KERN_SUCCESS && res.out.result == 0, res.kr, res.out.result)
    }

    private func writeBytes(_ info: SMCKeyInfo, data: [UInt8]) -> Bool {
        writeBytesDetailed(info, data: data).ok
    }

    private func writeUInt(_ info: SMCKeyInfo, value: UInt8) -> (ok: Bool, kr: kern_return_t, result: UInt8) {
        guard info.size >= 1 && info.size <= 32 else {
            return (false, KERN_INVALID_ARGUMENT, 0xFF)
        }
        var bytes = [UInt8](repeating: 0, count: Int(info.size))
        bytes[bytes.count - 1] = value
        return writeBytesDetailed(info, data: bytes)
    }

    private func writeRPMDetailed(_ info: SMCKeyInfo, rpm: Double) -> (ok: Bool, kr: kern_return_t, result: UInt8) {
        if info.type == Self.typeFlt && info.size == 4 {
            let val = Float(rpm)
            let bytes = withUnsafeBytes(of: val) { Array($0) }
            return writeBytesDetailed(info, data: bytes)
        } else if info.type == Self.typeFpe2 && info.size == 2 {
            let raw = UInt16(min(max((rpm * 4.0).rounded(), 0), 65535))
            return writeBytesDetailed(info, data: [UInt8((raw >> 8) & 0xff), UInt8(raw & 0xff)])
        }
        return (false, KERN_INVALID_ARGUMENT, 0xFE)
    }

    private func discoverFans() {
        guard let fNum = keyInfo("FNum"), let countVal = readDouble(fNum), countVal > 0 else { return }
        ftstKey = keyInfo("Ftst") ?? keyInfo("FTST")
        fsForceKey = keyInfo("FS! ")
        let count = min(Int(countVal.rounded()), 6)
        for i in 0..<count {
            guard let tg = keyInfo("F\(i)Tg") else { continue }
            // M5 uses lowercase F0md; M1-M4 Apple Silicon (incl. Mac mini) often uses uppercase F0Md
            let md = keyInfo("F\(i)md") ?? keyInfo("F\(i)Md")
            if let md, let initVal = readDouble(md) {
                initialModeByFan[i] = UInt8(min(max(Int(initVal.rounded()), 0), 255))
            }
            let ac = keyInfo("F\(i)Ac")
            let mn = keyInfo("F\(i)Mn").flatMap { readDouble($0) } ?? 1200.0
            let mx = keyInfo("F\(i)Mx").flatMap { readDouble($0) } ?? 6500.0
            let safeMin = mn >= 500.0 ? mn : 1000.0
            fans.append(FanEntry(
                index: i,
                modeKey: md,
                targetKey: tg,
                actualKey: ac,
                minRPM: safeMin,
                maxRPM: max(mx, safeMin + 200.0)
            ))
        }
    }

    func setAutoFan(index: Int) -> Bool {
        guard let fan = fans.first(where: { $0.index == index }) else { return false }
        var ok = true
        if let md = fan.modeKey {
            if !writeUInt(md, value: 0).ok {
                let fallback = initialModeByFan[fan.index] ?? 3
                ok = writeUInt(md, value: fallback).ok
            }
        }
        if let fs = fsForceKey, fs.size == 2, let raw = readBytes(fs), raw.count == 2 {
            let mask = (UInt16(raw[0]) << 8) | UInt16(raw[1])
            let updated = mask & ~(UInt16(1) << UInt16(fan.index))
            ok = writeBytes(fs, data: [UInt8((updated >> 8) & 0xff), UInt8(updated & 0xff)]) && ok
        }
        // If all fans are now in auto mode, release Ftst so thermalmonitord resumes full control
        if let ftst = ftstKey {
            let anyManual = fans.contains { f in
                guard let md = f.modeKey else { return false }
                return (readDouble(md) ?? 0) == 1
            }
            if !anyManual {
                _ = writeUInt(ftst, value: 0)
                ftstEngaged = false
            }
        }
        return ok
    }

    func setAutoAll() -> Bool {
        var ok = true
        for fan in fans {
            if let md = fan.modeKey {
                var fanOk = writeUInt(md, value: 0).ok
                if !fanOk {
                    let fallback = initialModeByFan[fan.index] ?? 3
                    fanOk = writeUInt(md, value: fallback).ok
                }
                ok = fanOk && ok
            }
        }
        if let fs = fsForceKey, fs.size == 2 {
            ok = writeBytes(fs, data: [0, 0]) && ok
        }
        if let ftst = ftstKey {
            _ = writeUInt(ftst, value: 0)
            ftstEngaged = false
        }
        return ok
    }

    func setFanRPM(index: Int, rpm: Double) -> Result<Double, HelperError> {
        guard let fan = fans.first(where: { $0.index == index }) else {
            return .failure(HelperError(message: "Fan \(index) not found"))
        }
        let clamped = min(max(rpm, fan.minRPM), fan.maxRPM)

        // Unlock thermalmonitord diagnostic override (required on M3/M4 Apple Silicon incl. Mac mini)
        if let ftst = ftstKey {
            let cur = readDouble(ftst) ?? 0
            if !ftstEngaged || cur != 1 {
                _ = writeUInt(ftst, value: 1)
                ftstEngaged = true
                usleep(150_000)
            }
        }

        // Enable manual mode on the fan
        if let md = fan.modeKey {
            let currentMode = readDouble(md) ?? -1
            if currentMode != 1 {
                var lastRes = writeUInt(md, value: 1)
                if !lastRes.ok {
                    // Retry up to 10 times (~2s) while thermalmonitord releases Mode 3
                    for _ in 0..<10 {
                        usleep(200_000)
                        if let ftst = ftstKey {
                            _ = writeUInt(ftst, value: 1)
                        }
                        lastRes = writeUInt(md, value: 1)
                        if lastRes.ok { break }
                    }
                }
                if !lastRes.ok {
                    let hex = String(format: "%02X", lastRes.result)
                    return .failure(HelperError(message: "Falha ao gravar \(md.name)=1 (kr=\(lastRes.kr) smc=0x\(hex))"))
                }
            }
        } else if let fs = fsForceKey, fs.size == 2 {
            // Intel SMC fallback via FS! bitmask
            let raw = readBytes(fs) ?? [0, 0]
            let mask = raw.count == 2 ? ((UInt16(raw[0]) << 8) | UInt16(raw[1])) : 0
            let updated = mask | (UInt16(1) << UInt16(fan.index))
            let res = writeBytesDetailed(fs, data: [UInt8((updated >> 8) & 0xff), UInt8(updated & 0xff)])
            if !res.ok {
                let hex = String(format: "%02X", res.result)
                return .failure(HelperError(message: "Falha ao gravar FS! (kr=\(res.kr) smc=0x\(hex))"))
            }
        } else {
            return .failure(HelperError(message: "Nenhuma chave SMC de modo encontrada (F\(index)md/F\(index)Md/FS!)"))
        }

        // Write target RPM (retry once after 100ms if SMC rejects right after mode switch)
        var tgRes = writeRPMDetailed(fan.targetKey, rpm: clamped)
        if !tgRes.ok {
            usleep(100_000)
            tgRes = writeRPMDetailed(fan.targetKey, rpm: clamped)
        }
        if !tgRes.ok {
            let hex = String(format: "%02X", tgRes.result)
            return .failure(HelperError(message: "Falha ao gravar \(fan.targetKey.name)=\(Int(clamped)) (kr=\(tgRes.kr) smc=0x\(hex))"))
        }
        return .success(clamped)
    }

    func diagSummary() -> String {
        let ftstStr = ftstKey?.name ?? "none"
        let fsStr = fsForceKey != nil ? "yes" : "no"
        var fanParts: [String] = []
        for fan in fans {
            let mdName = fan.modeKey?.name ?? "none"
            let modeVal = fan.modeKey.flatMap { readDouble($0) }.map { "\(Int($0.rounded()))" } ?? "?"
            let acVal = fan.actualKey.flatMap { readDouble($0) }.map { "\(Int($0.rounded()))" } ?? "?"
            let tgType = fromFourCC(fan.targetKey.type).trimmingCharacters(in: .whitespaces)
            fanParts.append("F\(fan.index):md=\(mdName),tg=\(fan.targetKey.name)(\(tgType)),mode=\(modeVal),ac=\(acVal),rng=\(Int(fan.minRPM))..\(Int(fan.maxRPM))")
        }
        return "v1.6.1 fans=\(fans.count) Ftst=\(ftstStr) FS!=\(fsStr) [\(fanParts.joined(separator: " | "))]"
    }

    func statusJSON() -> String {
        var items: [[String: Any]] = []
        for fan in fans {
            let mode = fan.modeKey.flatMap { readDouble($0) }.map { Int($0.rounded()) } ?? 0
            let target = readDouble(fan.targetKey) ?? 0
            let actual = fan.actualKey.flatMap { readDouble($0) } ?? 0
            items.append([
                "id": fan.index,
                "mode": mode,
                "targetRPM": target.rounded(),
                "actualRPM": actual.rounded(),
                "minRPM": fan.minRPM.rounded(),
                "maxRPM": fan.maxRPM.rounded()
            ])
        }
        let data = (try? JSONSerialization.data(withJSONObject: items, options: [])) ?? Data("[]".utf8)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    func printCheck() {
        print("MonitorMacFanHelper v1.6.1 — SMC check (uid=\(getuid()))")
        print("Ftst key: \(ftstKey?.name ?? "none") | FS! present: \(fsForceKey != nil)")
        print("Fans detected: \(fans.count)")
        for fan in fans {
            let mdName = fan.modeKey?.name ?? "none"
            let mode = fan.modeKey.flatMap { readDouble($0) }.map { Int($0.rounded()) } ?? -1
            let tg = readDouble(fan.targetKey) ?? -1
            let ac = fan.actualKey.flatMap { readDouble($0) } ?? -1
            let tgType = fromFourCC(fan.targetKey.type)
            print(String(format: "  Fan %d: modeKey=%s mode=%d actual=%.0f RPM target=%.0f RPM (type=%s) range=%.0f..%.0f RPM",
                         fan.index, (mdName as NSString).utf8String!, mode, ac, tg, (tgType as NSString).utf8String!, fan.minRPM, fan.maxRPM))
        }
    }
}

private let socketPath = "/var/run/com.monitormac.fanhelper.sock"
private let controller = SMCFanController()

if CommandLine.arguments.contains("--check-smc") {
    controller.printCheck()
    exit(0)
}

// Track manual mode & 15-second dead-man watchdog
let stateLock = NSLock()
var isManualActive = false
var lastKeepAlive = Date()

func restoreAuto() {
    stateLock.lock()
    let wasManual = isManualActive
    isManualActive = false
    stateLock.unlock()
    if wasManual {
        _ = controller.setAutoAll()
    } else {
        _ = controller.setAutoAll()
    }
}

// Clean shutdown handlers
signal(SIGTERM) { _ in
    _ = controller.setAutoAll()
    unlink(socketPath)
    exit(0)
}
signal(SIGINT) { _ in
    _ = controller.setAutoAll()
    unlink(socketPath)
    exit(0)
}
signal(SIGPIPE, SIG_IGN)

// Watchdog thread: resets fans to macOS AUTO if app stops talking for 15 seconds
DispatchQueue.global(qos: .utility).async {
    while true {
        Thread.sleep(forTimeInterval: 3.0)
        stateLock.lock()
        let shouldReset = isManualActive && Date().timeIntervalSince(lastKeepAlive) > 15.0
        if shouldReset {
            isManualActive = false
        }
        stateLock.unlock()
        if shouldReset {
            _ = controller.setAutoAll()
        }
    }
}

// Create Unix domain socket
unlink(socketPath)
let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
guard serverFD >= 0 else {
    fputs("Failed to create socket\n", stderr)
    exit(1)
}

var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let pathBytes = Array(socketPath.utf8)
withUnsafeMutableBytes(of: &addr.sun_path) { raw in
    for (i, b) in pathBytes.enumerated() where i < raw.count - 1 {
        raw[i] = b
    }
}

let bindResult = withUnsafePointer(to: &addr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
        bind(serverFD, sptr, socklen_t(MemoryLayout<sockaddr_un>.stride))
    }
}
guard bindResult == 0 else {
    fputs("Failed to bind \(socketPath): errno=\(errno)\n", stderr)
    exit(1)
}

// Allow non-root MonitorMac GUI app to send fan commands
chmod(socketPath, 0o666)

guard listen(serverFD, 8) == 0 else {
    fputs("Failed to listen on socket\n", stderr)
    exit(1)
}

func handleCommand(_ line: String) -> String {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = trimmed.split(separator: " ")
    guard let cmd = parts.first?.uppercased() else { return "ERR empty" }

    switch cmd {
    case "PING":
        stateLock.lock()
        lastKeepAlive = Date()
        stateLock.unlock()
        return "OK v1.6.1 fans=\(controller.fans.count)"

    case "DIAG":
        return "OK \(controller.diagSummary())"

    case "STATUS":
        return "OK \(controller.statusJSON())"

    case "AUTO":
        stateLock.lock()
        isManualActive = false
        lastKeepAlive = Date()
        stateLock.unlock()
        return controller.setAutoAll() ? "OK AUTO" : "ERR AUTO"

    case "AUTO_FAN":
        guard parts.count >= 2, let idx = Int(parts[1]) else {
            return "ERR usage: AUTO_FAN <index>"
        }
        stateLock.lock()
        lastKeepAlive = Date()
        stateLock.unlock()
        return controller.setAutoFan(index: idx) ? "OK AUTO_FAN \(idx)" : "ERR AUTO_FAN \(idx)"

    case "SET":
        guard parts.count >= 3,
              let idx = Int(parts[1]),
              let rpm = Double(parts[2]) else {
            return "ERR usage: SET <index> <rpm>"
        }
        switch controller.setFanRPM(index: idx, rpm: rpm) {
        case .success(let applied):
            stateLock.lock()
            isManualActive = true
            lastKeepAlive = Date()
            stateLock.unlock()
            return "OK SET \(idx) \(Int(applied.rounded()))"
        case .failure(let err):
            return "ERR \(err.message)"
        }

    case "SETALL":
        guard parts.count >= 2, let rpm = Double(parts[1]) else {
            return "ERR usage: SETALL <rpm>"
        }
        var lastErr: String?
        for fan in controller.fans {
            if case .failure(let err) = controller.setFanRPM(index: fan.index, rpm: rpm) {
                lastErr = err.message
            }
        }
        if let err = lastErr {
            return "ERR \(err)"
        }
        stateLock.lock()
        isManualActive = true
        lastKeepAlive = Date()
        stateLock.unlock()
        return "OK SETALL \(Int(rpm.rounded()))"

    default:
        return "ERR unknown command"
    }
}

while true {
    let clientFD = accept(serverFD, nil, nil)
    if clientFD < 0 { continue }

    var buf = [UInt8](repeating: 0, count: 1024)
    let n = read(clientFD, &buf, buf.count - 1)
    if n > 0 {
        let input = String(bytes: buf.prefix(n), encoding: .utf8) ?? ""
        let response = handleCommand(input) + "\n"
        _ = response.withCString { cstr in
            write(clientFD, cstr, strlen(cstr))
        }
    }
    close(clientFD)
}
