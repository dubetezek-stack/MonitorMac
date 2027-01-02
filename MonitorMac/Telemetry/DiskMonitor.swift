import Foundation
import IOKit

struct DiskSample: Sendable {
    let readBytesPerSec: Double
    let writeBytesPerSec: Double
    let readIOPS: Double
    let writeIOPS: Double
    let totalBytes: UInt64
    let freeBytes: UInt64
    let usedBytes: UInt64
    let totalReadBytes: UInt64
    let totalWriteBytes: UInt64
}

/// Discos físicos ligados agora, com partições e velocidade de cada um.
final class DiskInventory: @unchecked Sendable {
    typealias Counters = (rb: UInt64, wb: UInt64, ro: UInt64, wo: UInt64)
    private let lock = NSLock()
    private var units: [DiskUnit] = []
    private var last: [String: Counters] = [:]
    private var lastTime: TimeInterval = 0
    private var scanned: TimeInterval = -1000
    private var seen = Set<String>()
    private var scanning = false

    /// Contadores de cada disco físico. Imagens de disco (.dmg, simuladores) ficam de fora.
    static func counters() -> [String: (c: Counters, isInternal: Bool)] {
        var out: [String: (Counters, Bool)] = [:], iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS else { return out }
        defer { IOObjectRelease(iter) }
        while case let s = IOIteratorNext(iter), s != 0 {
            defer { IOObjectRelease(s) }
            let up = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            let proto = IORegistryEntrySearchCFProperty(s, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault, up) as? [String: Any]
            let bus = proto?["Physical Interconnect"] as? String ?? ""
            guard bus != "Virtual Interface", bus != "Disk Image",
                  let bsd = IORegistryEntrySearchCFProperty(s, kIOServicePlane, "BSD Name" as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively)) as? String,
                  let st = IORegistryEntryCreateCFProperty(s, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else { continue }
            func n(_ k: String) -> UInt64 { (st[k] as? NSNumber)?.uint64Value ?? 0 }
            out[bsd] = ((n("Bytes (Read)"), n("Bytes (Write)"), n("Operations (Read)"), n("Operations (Write)")), proto?["Physical Interconnect Location"] as? String == "Internal")
        }
        return out
    }

    func sample() -> [DiskUnit] {
        let now = ProcessInfo.processInfo.systemUptime, cur = Self.counters(), ids = Set(cur.keys)
        lock.lock(); defer { lock.unlock() }
        if !scanning, ids != seen || now - scanned > 30 {
            scanning = true; seen = ids; scanned = now
            DispatchQueue.global(qos: .utility).async { [self] in let u = Self.scan(ids); lock.withLock { units = u; scanning = false } }
        }
        let dt = max(now - lastTime, 0.05)
        defer { last = cur.mapValues(\.c); lastTime = now }
        return units.filter { ids.contains($0.id) }.map { u in
            var u = u
            if let c = cur[u.id]?.c, let p = last[u.id] {
                func r(_ a: UInt64, _ b: UInt64) -> Double { a >= b ? Double(a - b) / dt : 0 }
                u.readBytesPerSec = r(c.rb, p.rb); u.writeBytesPerSec = r(c.wb, p.wb); u.readIOPS = r(c.ro, p.ro); u.writeIOPS = r(c.wo, p.wo)
            }
            return u
        }
    }

    private static func plist(_ args: [String]) -> [String: Any]? {
        let p = Process(), pipe = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil"); p.arguments = args; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]
    }

    static func scan(_ ids: Set<String>) -> [DiskUnit] { units(from: plist(["list", "-plist"]) ?? [:], ids: ids) { plist(["info", "-plist", $0]) ?? [:] } }

    static func units(from list: [String: Any], ids: Set<String>, info: (String) -> [String: Any]) -> [DiskUnit] {
        typealias D = [String: Any]
        let all = list["AllDisksAndPartitions"] as? [D] ?? []
        func u64(_ d: D, _ k: String) -> UInt64 { (d[k] as? NSNumber)?.uint64Value ?? 0 }
        func id(_ d: D) -> String { d["DeviceIdentifier"] as? String ?? "" }
        // contêiner APFS que mora em cada partição
        var home: [String: D] = [:]
        for d in all { for s in d["APFSPhysicalStores"] as? [D] ?? [] { home[id(s)] = d } }

        let names = ["Data": "Dados", "Preboot": "Inicialização", "Recovery": "Recuperação", "VM": "Memória em disco (swap)", "Update": "Atualizações do macOS"]
        func part(_ p: D) -> DiskPart {
            let raw = p["Content"] as? String ?? "", me = id(p)
            if let c = home[me] {
                var seen = Set<String>(), vols: [DiskPart] = []
                for v in c["APFSVolumes"] as? [D] ?? [] {
                    let vid = id(v); guard vid.filter({ $0 == "s" }).count < 3, seen.insert(vid).inserted else { continue } // "disk3s1s1" é a mesma parte vista de novo
                    let mount = v["MountPoint"] as? String ?? (v["MountedSnapshots"] as? [D])?.compactMap { $0["SnapshotMountPoint"] as? String }.first
                    vols.append(DiskPart(id: vid, name: names[v["VolumeName"] as? String ?? ""] ?? v["VolumeName"] as? String ?? vid, kind: "Volume APFS", mount: mount, bytes: u64(v, "Size"), usedBytes: u64(v, "CapacityInUse")))
                }
                let name: String
                switch raw { case "Apple_APFS_ISC": name = "Inicialização segura"; case "Apple_APFS_Recovery": name = "Recuperação"; default: name = vols.first { $0.mount == "/" }?.name ?? vols.first?.name ?? "Contêiner APFS" }
                return DiskPart(id: me, name: name, kind: "APFS", bytes: u64(p, "Size"), usedBytes: vols.reduce(0) { $0 + ($1.usedBytes ?? 0) }, volumes: vols.sorted { ($0.usedBytes ?? 0) > ($1.usedBytes ?? 0) })
            }
            let mount = p["MountPoint"] as? String; var used: UInt64?
            if let mount, let v = try? URL(fileURLWithPath: mount).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]), let t = v.volumeTotalCapacity, let a = v.volumeAvailableCapacity { used = UInt64(max(0, t - a)) }
            let kinds = ["EFI": "EFI", "Apple_HFS": "Mac OS Expandido", "Microsoft Basic Data": "exFAT ou NTFS", "Windows_NTFS": "exFAT ou NTFS", "DOS_FAT_32": "FAT32", "Windows_FAT_32": "FAT32", "Linux Filesystem": "Linux", "Apple_Boot": "Inicialização"]
            return DiskPart(id: me, name: (p["VolumeName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (raw == "EFI" ? "Sistema EFI" : "Sem nome"), kind: kinds[raw] ?? (raw.isEmpty ? "Desconhecido" : raw), mount: mount, bytes: u64(p, "Size"), usedBytes: used)
        }

        return all.filter { ids.contains(id($0)) }.map { d in
            let i = info(id(d)), parts = d["Partitions"] as? [D] ?? [], bus = i["BusProtocol"] as? String ?? "", inside = i["Internal"] as? Bool ?? false, smart = i["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? D
            // disco sem tabela de partições: ele mesmo é a única parte
            let list = parts.isEmpty ? [part(d)] : parts.map(part)
            let status = i["SMARTStatus"] as? String
            return DiskUnit(id: id(d), name: (i["MediaName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id(d), bus: inside ? "Interno" : bus.contains("PCI") ? "Thunderbolt" : bus.isEmpty ? "Externo" : bus, isInternal: inside, isSSD: i["SolidState"] as? Bool ?? false,
                            bytes: u64(d, "Size"), parts: list, health: status == "Verified" ? "Boa" : status == "Failing" ? "Com falha, faça uma cópia" : nil,
                            wearPercent: (smart?["PERCENTAGE_USED"] as? NSNumber)?.intValue, powerOnHours: (smart?["POWER_ON_HOURS_0"] as? NSNumber)?.intValue)
        }.sorted { ($0.isInternal ? 0 : 1, $0.id) < ($1.isInternal ? 0 : 1, $1.id) }
    }
}

final class DiskMonitor {
    private let lock = NSLock()
    private var prevReadBytes: UInt64?
    private var prevWriteBytes: UInt64?
    private var prevReadOps: UInt64?
    private var prevWriteOps: UInt64?
    private var prevTime: TimeInterval?

    /// Só o disco interno; os outros têm a própria tela. Sem disco interno (raro), soma todos.
    private static func readTotals() -> (readB: UInt64, writeB: UInt64, readOps: UInt64, writeOps: UInt64) {
        let all = DiskInventory.counters().values, mine = all.contains { $0.isInternal } ? all.filter(\.isInternal) : Array(all)
        return mine.reduce((0, 0, 0, 0)) { ($0.0 &+ $1.c.rb, $0.1 &+ $1.c.wb, $0.2 &+ $1.c.ro, $0.3 &+ $1.c.wo) }
    }

    private var room: (total: UInt64, free: UInt64) = (0, 0), roomTime: TimeInterval = -100
    private static func readCapacity() -> (total: UInt64, free: UInt64) {
        let rootURL = URL(fileURLWithPath: "/")
        if let vals = try? rootURL.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            let total = UInt64(max(vals.volumeTotalCapacity ?? 0, 0))
            let availImportant = vals.volumeAvailableCapacityForImportantUsage
            let availStandard = vals.volumeAvailableCapacity.map { Int64($0) }
            let free = UInt64(max(availImportant ?? availStandard ?? 0, 0))
            return (total, min(free, total))
        }
        return (0, 0)
    }

    func sample() -> DiskSample {
        lock.lock()
        defer { lock.unlock() }

        let now = ProcessInfo.processInfo.systemUptime
        let cur = Self.readTotals()
        if now - roomTime > 20 { room = Self.readCapacity(); roomTime = now } // perguntar o espaço livre ao macOS é caro, e ele muda devagar
        let cap = room

        var readBPS: Double = 0
        var writeBPS: Double = 0
        var readIOPS: Double = 0
        var writeIOPS: Double = 0

        if let pTime = prevTime, let pRB = prevReadBytes, let pWB = prevWriteBytes,
           let pRO = prevReadOps, let pWO = prevWriteOps {
            let dt = max(now - pTime, 0.05)
            readBPS = cur.readB >= pRB ? Double(cur.readB - pRB) / dt : 0
            writeBPS = cur.writeB >= pWB ? Double(cur.writeB - pWB) / dt : 0
            readIOPS = cur.readOps >= pRO ? Double(cur.readOps - pRO) / dt : 0
            writeIOPS = cur.writeOps >= pWO ? Double(cur.writeOps - pWO) / dt : 0
        }

        prevTime = now
        prevReadBytes = cur.readB
        prevWriteBytes = cur.writeB
        prevReadOps = cur.readOps
        prevWriteOps = cur.writeOps

        return DiskSample(
            readBytesPerSec: readBPS,
            writeBytesPerSec: writeBPS,
            readIOPS: readIOPS,
            writeIOPS: writeIOPS,
            totalBytes: cap.total,
            freeBytes: cap.free,
            usedBytes: cap.total > cap.free ? cap.total - cap.free : 0,
            totalReadBytes: cur.readB,
            totalWriteBytes: cur.writeB
        )
    }
}
