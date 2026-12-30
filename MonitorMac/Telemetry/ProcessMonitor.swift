import Foundation
import Darwin

struct ProcessMetric: Identifiable, Sendable, Equatable {
    let id: Int32
    let name: String
    let path: String
    let cpuPercent: Double
    let memoryBytes: UInt64
    let threads: Int
}

struct ProcessSnapshot: Sendable {
    let totalProcesses: Int
    let totalThreads: Int
    let processes: [ProcessMetric]
}

final class ProcessMonitor {
    private struct CachedProcMeta {
        let startSec: UInt64
        let name: String
        let path: String
    }

    private let lock = NSLock()
    private var prevCPUNanos: [Int32: UInt64] = [:]
    private var metaCache: [Int32: CachedProcMeta] = [:]
    private var prevTime: TimeInterval?
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        self.timebaseNumer = UInt64(tb.numer == 0 ? 1 : tb.numer)
        self.timebaseDenom = UInt64(tb.denom == 0 ? 1 : tb.denom)
    }

    private func ticksToNanos(_ ticks: UInt64) -> UInt64 {
        let (q, r) = ticks.quotientAndRemainder(dividingBy: timebaseDenom)
        return q &* timebaseNumer &+ (r &* timebaseNumer) / timebaseDenom
    }

    func sample(limit: Int = 200) -> ProcessSnapshot {
        lock.lock()
        defer { lock.unlock() }

        let now = ProcessInfo.processInfo.systemUptime
        let dtNanos: Double? = prevTime.map { max((now - $0) * 1_000_000_000.0, 50_000_000.0) }

        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else {
            return ProcessSnapshot(totalProcesses: 0, totalThreads: 0, processes: [])
        }

        let capacity = Int(estimated) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesWritten = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        let count = bytesWritten > 0 ? Int(bytesWritten) : 0

        var newCPUNanos: [Int32: UInt64] = [:]
        newCPUNanos.reserveCapacity(count)
        var newMetaCache: [Int32: CachedProcMeta] = [:]
        newMetaCache.reserveCapacity(count)

        var list: [ProcessMetric] = []
        list.reserveCapacity(count)
        var totalThreads = 0

        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 0 { continue }

            var taskAll = proc_taskallinfo()
            let size = Int32(MemoryLayout<proc_taskallinfo>.stride)
            let res = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskAll, size)
            guard res == size else { continue }

            let threads = Int(taskAll.ptinfo.pti_threadnum)
            totalThreads += threads

            let totalTicks = taskAll.ptinfo.pti_total_user &+ taskAll.ptinfo.pti_total_system
            let cpuNanos = ticksToNanos(totalTicks)
            newCPUNanos[pid] = cpuNanos

            var cpuPct: Double = 0
            if let dt = dtNanos, let prev = prevCPUNanos[pid], cpuNanos >= prev {
                cpuPct = Double(cpuNanos - prev) / dt * 100.0
            }

            let mem = UInt64(taskAll.ptinfo.pti_resident_size)
            let startSec = UInt64(taskAll.pbsd.pbi_start_tvsec)

            let procName: String
            let procPath: String
            if let cached = metaCache[pid], cached.startSec == startSec {
                procName = cached.name
                procPath = cached.path
            } else {
                var resolvedName = ""
                var resolvedPath = ""
                let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
                if pathLen > 0 {
                    resolvedPath = String(cString: pathBuf)
                    resolvedName = (resolvedPath as NSString).lastPathComponent
                }
                if resolvedName.isEmpty {
                    resolvedName = withUnsafeBytes(of: taskAll.pbsd.pbi_name) { raw in
                        let ptr = raw.baseAddress!.assumingMemoryBound(to: CChar.self)
                        return String(cString: ptr)
                    }
                }
                if resolvedName.isEmpty {
                    resolvedName = withUnsafeBytes(of: taskAll.pbsd.pbi_comm) { raw in
                        let ptr = raw.baseAddress!.assumingMemoryBound(to: CChar.self)
                        return String(cString: ptr)
                    }
                }
                if resolvedName.isEmpty {
                    resolvedName = "pid \(pid)"
                }
                procName = resolvedName
                procPath = resolvedPath
            }
            newMetaCache[pid] = CachedProcMeta(startSec: startSec, name: procName, path: procPath)

            list.append(ProcessMetric(
                id: pid,
                name: procName,
                path: procPath,
                cpuPercent: min(max(cpuPct, 0), 100.0 * Double(ProcessInfo.processInfo.processorCount)),
                memoryBytes: mem,
                threads: threads
            ))
        }

        prevCPUNanos = newCPUNanos
        metaCache = newMetaCache
        prevTime = now

        let sorted = list.sorted { $0.cpuPercent > $1.cpuPercent }
        return ProcessSnapshot(
            totalProcesses: list.count,
            totalThreads: totalThreads,
            processes: Array(sorted.prefix(limit))
        )
    }

    static func terminate(pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        return kill(pid, SIGTERM) == 0
    }
}
