import Foundation
import IOKit

struct PowerClockSample: Sendable {
    var cpuTier0ClockMHz: Double?
    var cpuTier0MaxMHz: Double?
    var cpuTier1ClockMHz: Double?
    var cpuTier1MaxMHz: Double?
    var cpuOverallClockMHz: Double?
    var gpuClockMHz: Double?
    var gpuMaxMHz: Double?
    var cpuPowerW: Double?
    var gpuPowerW: Double?
    var anePowerW: Double?
    var dramPowerW: Double?
}

final class PowerClockMonitor {
    private typealias CopyChannelsFunc = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias MergeChannelsFunc = @convention(c) (CFMutableDictionary, CFDictionary, CFTypeRef?) -> Void
    private typealias CreateSubFunc = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?, UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias CreateSamplesFunc = @convention(c) (OpaquePointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateDeltaFunc = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias GetStringFunc = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias SimpleGetIntFunc = @convention(c) (CFDictionary, Int32) -> Int64
    private typealias StateGetCountFunc = @convention(c) (CFDictionary) -> Int32
    private typealias StateGetNameFunc = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    private typealias StateGetResFunc = @convention(c) (CFDictionary, Int32) -> Int64

    private let lock = NSLock()

    // pmgr MHz tables
    private var tier0FreqsMHz: [Double] = []
    private var tier1FreqsMHz: [Double] = []
    private var gpuFreqsMHz: [Double] = []

    // IOReport dynamic handles
    private var handle: UnsafeMutableRawPointer?
    private var subscription: OpaquePointer?
    private var subscribedChannels: CFMutableDictionary?
    private var createSamples: CreateSamplesFunc?
    private var createDelta: CreateDeltaFunc?
    private var getGroup: GetStringFunc?
    private var getName: GetStringFunc?
    private var getUnit: GetStringFunc?
    private var simpleInt: SimpleGetIntFunc?
    private var stateCount: StateGetCountFunc?
    private var stateName: StateGetNameFunc?
    private var stateResidency: StateGetResFunc?

    private var prevSample: CFDictionary?
    private var prevTime: TimeInterval?

    init() {
        loadPMGRTables()
        setupIOReport()
    }

    deinit {
        if let handle {
            dlclose(handle)
        }
    }

    private static func parseFreqTable(from data: Data) -> [Double] {
        var freqs: [Double] = []
        let count = data.count / 8
        freqs.reserveCapacity(count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let rawVal = raw.loadUnaligned(fromByteOffset: i * 8, as: UInt32.self)
                guard rawVal > 0 else { continue }
                let mhz: Double
                if rawVal > 100_000_000 {
                    // Frequency stored in Hz (e.g., 338_000_000 -> 338 MHz)
                    mhz = Double(rawVal) / 1_000_000.0
                } else if rawVal > 100_000 {
                    // Frequency stored in kHz (e.g., 1_308_000 -> 1308 MHz on M5 Pro)
                    mhz = Double(rawVal) / 1_000.0
                } else {
                    continue
                }
                // Sanity range: 50 MHz .. 8000 MHz
                if mhz >= 50.0 && mhz <= 8000.0 {
                    freqs.append(mhz)
                }
            }
        }
        return freqs.sorted()
    }

    private func loadPMGRTables() {
        let pmgr = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("pmgr"))
        guard pmgr != 0 else { return }
        defer { IOObjectRelease(pmgr) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(pmgr, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return
        }

        func firstTable(_ keys: [String]) -> [Double] {
            for k in keys {
                if let d = props[k] as? Data {
                    let parsed = Self.parseFreqTable(from: d)
                    if !parsed.isEmpty {
                        return parsed
                    }
                }
            }
            return []
        }

        tier0FreqsMHz = firstTable(["voltage-states5-sram", "voltage-states5"])
        tier1FreqsMHz = firstTable(["voltage-states22-sram", "voltage-states1-sram", "voltage-states1"])
        gpuFreqsMHz = firstTable(["voltage-states9-sram", "voltage-states9"])
    }

    private func setupIOReport() {
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return }
        guard
            let copySym = dlsym(h, "IOReportCopyChannelsInGroup"),
            let mergeSym = dlsym(h, "IOReportMergeChannels"),
            let subSym = dlsym(h, "IOReportCreateSubscription"),
            let sampleSym = dlsym(h, "IOReportCreateSamples"),
            let deltaSym = dlsym(h, "IOReportCreateSamplesDelta"),
            let grpSym = dlsym(h, "IOReportChannelGetGroup"),
            let nameSym = dlsym(h, "IOReportChannelGetChannelName"),
            let unitSym = dlsym(h, "IOReportChannelGetUnitLabel"),
            let intSym = dlsym(h, "IOReportSimpleGetIntegerValue"),
            let scntSym = dlsym(h, "IOReportStateGetCount"),
            let snameSym = dlsym(h, "IOReportStateGetNameForIndex"),
            let sresSym = dlsym(h, "IOReportStateGetResidency")
        else {
            dlclose(h)
            return
        }

        let copyGroup = unsafeBitCast(copySym, to: CopyChannelsFunc.self)
        let mergeChannels = unsafeBitCast(mergeSym, to: MergeChannelsFunc.self)
        let createSub = unsafeBitCast(subSym, to: CreateSubFunc.self)

        let energy = copyGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue()
        let cpuStats = copyGroup("CPU Stats" as CFString, "CPU Core Performance States" as CFString, 0, 0, 0)?.takeRetainedValue()
        let gpuStats = copyGroup("GPU Stats" as CFString, "GPU Performance States" as CFString, 0, 0, 0)?.takeRetainedValue()

        guard let base = energy ?? cpuStats ?? gpuStats,
              let merged = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, base) else {
            dlclose(h)
            return
        }

        if let e = energy, base !== e { mergeChannels(merged, e, nil) }
        if let c = cpuStats, base !== c { mergeChannels(merged, c, nil) }
        if let g = gpuStats, base !== g { mergeChannels(merged, g, nil) }

        var subCh: Unmanaged<CFMutableDictionary>?
        guard let sub = createSub(nil, merged, &subCh, 0, nil),
              let sc = subCh?.takeRetainedValue() else {
            dlclose(h)
            return
        }

        self.handle = h
        self.subscription = sub
        self.subscribedChannels = sc
        self.createSamples = unsafeBitCast(sampleSym, to: CreateSamplesFunc.self)
        self.createDelta = unsafeBitCast(deltaSym, to: CreateDeltaFunc.self)
        self.getGroup = unsafeBitCast(grpSym, to: GetStringFunc.self)
        self.getName = unsafeBitCast(nameSym, to: GetStringFunc.self)
        self.getUnit = unsafeBitCast(unitSym, to: GetStringFunc.self)
        self.simpleInt = unsafeBitCast(intSym, to: SimpleGetIntFunc.self)
        self.stateCount = unsafeBitCast(scntSym, to: StateGetCountFunc.self)
        self.stateName = unsafeBitCast(snameSym, to: StateGetNameFunc.self)
        self.stateResidency = unsafeBitCast(sresSym, to: StateGetResFunc.self)
    }

    private func energyToJoules(raw: Int64, unit: String) -> Double {
        guard raw > 0 else { return 0 }
        let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "nJ": return Double(raw) * 1e-9
        case "uJ": return Double(raw) * 1e-6
        case "mJ": return Double(raw) * 1e-3
        case "J":  return Double(raw)
        default:   return 0
        }
    }

    private func weightedFreqMHz(channel: CFDictionary, freqs: [Double]) -> (freq: Double, activeRes: Int64)? {
        guard !freqs.isEmpty,
              let stateCount, let stateName, let stateResidency else {
            return nil
        }

        let n = Int(stateCount(channel))
        guard n > 0 else { return nil }

        var activeEntries: [(res: Int64, name: String)] = []
        activeEntries.reserveCapacity(n)

        for i in 0..<n {
            let name = stateName(channel, Int32(i))?.takeUnretainedValue() as String? ?? ""
            let upper = name.uppercased()
            if upper == "DOWN" || upper == "IDLE" || upper == "OFF" {
                continue
            }
            let res = stateResidency(channel, Int32(i))
            activeEntries.append((res, name))
        }

        guard !activeEntries.isEmpty else { return nil }

        var weightedSum: Double = 0
        var totalActive: Int64 = 0
        let activeCount = activeEntries.count

        for (idx, entry) in activeEntries.enumerated() {
            guard entry.res > 0 else { continue }
            let freqIdx: Int
            if activeCount == freqs.count {
                freqIdx = idx
            } else if activeCount > 1 {
                let ratio = Double(idx) / Double(activeCount - 1)
                freqIdx = min(Int((ratio * Double(freqs.count - 1)).rounded()), freqs.count - 1)
            } else {
                freqIdx = freqs.count - 1
            }
            weightedSum += Double(entry.res) * freqs[freqIdx]
            totalActive += entry.res
        }

        guard totalActive > 0 else { return nil }
        return (weightedSum / Double(totalActive), totalActive)
    }

    func sample() -> PowerClockSample {
        lock.lock()
        defer { lock.unlock() }

        var out = PowerClockSample(
            cpuTier0MaxMHz: tier0FreqsMHz.last,
            cpuTier1MaxMHz: tier1FreqsMHz.last,
            gpuMaxMHz: gpuFreqsMHz.last
        )

        guard let sub = subscription,
              let sc = subscribedChannels,
              let createSamples,
              let createDelta,
              let getGroup,
              let getName,
              let getUnit,
              let simpleInt else {
            return out
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard let curSample = createSamples(sub, sc, nil)?.takeRetainedValue() else {
            return out
        }

        guard let prev = prevSample, let pTime = prevTime else {
            prevSample = curSample
            prevTime = now
            return out
        }

        let dt = max(now - pTime, 0.05)
        prevSample = curSample
        prevTime = now

        guard let deltaCF = createDelta(prev, curSample, nil)?.takeRetainedValue(),
              let deltaDict = deltaCF as? [String: Any],
              let channels = deltaDict["IOReportChannels"] as? [CFDictionary] else {
            return out
        }

        var cpuEnergyJ: Double = 0
        var gpuEnergyJ: Double = 0
        var aneEnergyJ: Double = 0
        var dramEnergyJ: Double = 0

        var t0Weighted: Double = 0
        var t0Active: Int64 = 0
        var t1Weighted: Double = 0
        var t1Active: Int64 = 0
        var gpuMHz: Double?

        for ch in channels {
            let group = getGroup(ch)?.takeUnretainedValue() as String? ?? ""
            let name = getName(ch)?.takeUnretainedValue() as String? ?? ""

            if group == "Energy Model" {
                let unit = getUnit(ch)?.takeUnretainedValue() as String? ?? ""
                let raw = simpleInt(ch, 0)
                let joules = energyToJoules(raw: raw, unit: unit)
                guard joules > 0 else { continue }

                if name == "CPU Energy" {
                    cpuEnergyJ += joules
                } else if name == "GPU Energy" {
                    gpuEnergyJ += joules
                } else if name == "ANE Energy" {
                    aneEnergyJ += joules
                } else if name == "DRAM Energy" {
                    dramEnergyJ += joules
                }
            } else if group == "CPU Stats" {
                if name.hasPrefix("PCPU") {
                    if let res = weightedFreqMHz(channel: ch, freqs: tier0FreqsMHz) {
                        t0Weighted += res.freq * Double(res.activeRes)
                        t0Active += res.activeRes
                    }
                } else if name.hasPrefix("MCPU") || name.hasPrefix("ECPU") {
                    if let res = weightedFreqMHz(channel: ch, freqs: tier1FreqsMHz) {
                        t1Weighted += res.freq * Double(res.activeRes)
                        t1Active += res.activeRes
                    }
                }
            } else if group == "GPU Stats" && name == "GPUPH" {
                if let res = weightedFreqMHz(channel: ch, freqs: gpuFreqsMHz) {
                    gpuMHz = res.freq
                }
            }
        }

        if t0Active > 0 {
            out.cpuTier0ClockMHz = t0Weighted / Double(t0Active)
        }
        if t1Active > 0 {
            out.cpuTier1ClockMHz = t1Weighted / Double(t1Active)
        }
        if (t0Active + t1Active) > 0 {
            out.cpuOverallClockMHz = (t0Weighted + t1Weighted) / Double(t0Active + t1Active)
        } else if let c0 = out.cpuTier0ClockMHz {
            out.cpuOverallClockMHz = c0
        } else if let c1 = out.cpuTier1ClockMHz {
            out.cpuOverallClockMHz = c1
        }

        out.gpuClockMHz = gpuMHz

        if cpuEnergyJ > 0 { out.cpuPowerW = cpuEnergyJ / dt }
        if gpuEnergyJ > 0 { out.gpuPowerW = gpuEnergyJ / dt }
        if aneEnergyJ > 0 { out.anePowerW = aneEnergyJ / dt }
        if dramEnergyJ > 0 { out.dramPowerW = dramEnergyJ / dt }

        return out
    }
}
