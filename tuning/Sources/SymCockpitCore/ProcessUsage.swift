import Foundation

/// Which resource a process listing is ranked by.
public enum ProcessSortKey: String, Codable, Sendable, CaseIterable {
    case cpu
    case memory
    /// Per-process GPU time. Unlike ``cpu``/``memory``, this cannot be read
    /// via libproc — it comes from the IORegistry's `AppUsage` counters
    /// (unprivileged) and, only when those are not exposed, from `powermetrics`,
    /// which needs root. The Rust agent samples both; the Swift sources are gone.
    case gpu

    public var displayName: String {
        switch self {
        case .cpu: return "CPU"
        // "Memory" reads ambiguously (disk vs. RAM); this is resident memory.
        case .memory: return "RAM"
        case .gpu: return "GPU"
        }
    }
}

/// One process's resource usage at a point in time.
public struct ProcessUsage: Codable, Equatable, Sendable, Identifiable {
    public let pid: Int32
    /// Executable name (`Safari`, `kernel_task`, …).
    public let name: String
    /// Share of one CPU core, as a percentage. `200` means two cores fully
    /// busy — same convention as Activity Monitor. `nil` until a second sample
    /// exists to difference against.
    public let cpuPercent: Double?
    /// Resident memory in bytes.
    public let memoryBytes: UInt64
    /// Thread count, when the kernel reported it.
    public let threadCount: Int?
    /// Share of GPU time attributed to this process, as a
    /// percentage of the sample window. `nil` unless this report came from
    /// ``ProcessSortKey/gpu`` sampling — the CPU/memory (libproc) source never
    /// populates it.
    public let gpuPercent: Double?

    public var id: Int32 { pid }

    public init(
        pid: Int32,
        name: String,
        cpuPercent: Double?,
        memoryBytes: UInt64,
        threadCount: Int? = nil,
        gpuPercent: Double? = nil
    ) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.threadCount = threadCount
        self.gpuPercent = gpuPercent
    }
}

/// A ranked process listing.
public struct ProcessUsageReport: Codable, Equatable, Sendable {
    public let sortedBy: ProcessSortKey
    /// The top `limit` processes, ranked by ``sortedBy``.
    public let processes: [ProcessUsage]
    /// How many processes were readable in this sample.
    public let sampledProcessCount: Int
    /// How many processes exist but could not be read (other users / root).
    public let unreadableProcessCount: Int
    public let notes: [String]
    /// Additive codes aligned with `notes` (#474): `{"code": ..., "args": [...]}` or `null`.
    public let noteCodes: [AgentJSON]?

    public init(
        sortedBy: ProcessSortKey,
        processes: [ProcessUsage],
        sampledProcessCount: Int,
        unreadableProcessCount: Int,
        notes: [String] = [],
        noteCodes: [AgentJSON]? = nil
    ) {
        self.sortedBy = sortedBy
        self.processes = processes
        self.sampledProcessCount = sampledProcessCount
        self.unreadableProcessCount = unreadableProcessCount
        self.notes = notes
        self.noteCodes = noteCodes
    }

    /// The notes in the user's language when the agent sent a known code.
    public var localizedNotes: [String] {
        notes.enumerated().map { index, text in
            guard let codes = noteCodes, index < codes.count,
                  case .object(let object) = codes[index] else { return text }
            return AgentText.resolved(
                AgentText.Coding(code: object["code"], args: object["args"]),
                fallback: text
            )
        }
    }

    public static let empty = ProcessUsageReport(
        sortedBy: .cpu,
        processes: [],
        sampledProcessCount: 0,
        unreadableProcessCount: 0
    )
}

// MARK: - Sampling

/// A raw per-process reading, before CPU percentages exist.
public struct ProcessSample: Equatable, Sendable {
    public let pid: Int32
    public let name: String
    /// Cumulative CPU time (user + system) in nanoseconds since process start.
    public let cpuTimeNanoseconds: UInt64
    public let memoryBytes: UInt64
    public let threadCount: Int?
    /// GPU usage when a source can provide it alongside the raw sample.
    public let gpuPercent: Double?

    public init(
        pid: Int32,
        name: String,
        cpuTimeNanoseconds: UInt64,
        memoryBytes: UInt64,
        threadCount: Int? = nil,
        gpuPercent: Double? = nil
    ) {
        self.pid = pid
        self.name = name
        self.cpuTimeNanoseconds = cpuTimeNanoseconds
        self.memoryBytes = memoryBytes
        self.threadCount = threadCount
        self.gpuPercent = gpuPercent
    }
}

/// One sweep over the process table.
public struct ProcessSampleSet: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let samples: [ProcessSample]
    /// Processes the kernel refused to describe (a different user's, typically).
    public let unreadableCount: Int

    public init(timestamp: TimeInterval, samples: [ProcessSample], unreadableCount: Int) {
        self.timestamp = timestamp
        self.samples = samples
        self.unreadableCount = unreadableCount
    }
}

public protocol ProcessSampleSource: Sendable {
    /// Take a sweep over the process table.
    ///
    /// `knownNames` lets a caller reuse names it already resolved: a PID the
    /// source has seen before does not pay for `proc_pidpath` again. The
    /// returned tuple carries the sweep plus the names resolved *on this call*
    /// (the PIDs that were absent from `knownNames`), so the caller can keep
    /// its cache in sync without re-reading the table.
    func sample(knownNames: [Int32: String]) -> (set: ProcessSampleSet, resolvedNames: [Int32: String])
}

/// Turns two sweeps into a ranked report.
///
/// CPU usage is a *rate*, so it only exists between two samples: the first call
/// after launch reports memory and `nil` CPU rather than the meaningless
/// "average since boot" figure `ps` prints.
public enum ProcessUsageRanking: Sendable {

    /// Build a report from the newest sweep and the one before it.
    ///
    /// - Parameters:
    ///   - current: the sweep just taken.
    ///   - previous: the sweep before it, or `nil` on the first call.
    ///   - sortedBy: ranking key.
    ///   - limit: how many processes to keep.
    public static func report(
        current: ProcessSampleSet,
        previous: ProcessSampleSet?,
        sortedBy: ProcessSortKey,
        limit: Int
    ) -> ProcessUsageReport {
        let elapsed = previous.map { current.timestamp - $0.timestamp } ?? 0
        var previousCPU: [Int32: UInt64] = [:]
        if let previous, elapsed > 0 {
            previousCPU.reserveCapacity(previous.samples.count)
            for sample in previous.samples { previousCPU[sample.pid] = sample.cpuTimeNanoseconds }
        }

        var usages: [ProcessUsage] = []
        usages.reserveCapacity(current.samples.count)
        for sample in current.samples {
            var percent: Double?
            if elapsed > 0, let before = previousCPU[sample.pid] {
                // A restarted PID can report *less* CPU time than last sweep;
                // treat that as "no usable delta" rather than underflowing.
                if sample.cpuTimeNanoseconds >= before {
                    let deltaSeconds = Double(sample.cpuTimeNanoseconds - before) / 1_000_000_000
                    percent = max(0, deltaSeconds / elapsed * 100)
                }
            }
            usages.append(ProcessUsage(
                pid: sample.pid,
                name: sample.name,
                cpuPercent: percent,
                memoryBytes: sample.memoryBytes,
                threadCount: sample.threadCount,
                gpuPercent: sample.gpuPercent
            ))
        }

        let ranked: [ProcessUsage]
        switch sortedBy {
        case .cpu:
            ranked = usages.sorted {
                let left = $0.cpuPercent ?? -1
                let right = $1.cpuPercent ?? -1
                // Memory breaks ties, so the first sample (no CPU deltas yet)
                // still shows a meaningful ordering instead of PID order.
                if left == right { return $0.memoryBytes > $1.memoryBytes }
                return left > right
            }
        case .memory:
            ranked = usages.sorted { $0.memoryBytes > $1.memoryBytes }
        case .gpu:
            // Unreachable in practice: libproc sweeps never populate
            // `gpuPercent`, GPU rows come from the GPU process source. Handled here anyway so the
            // switch stays exhaustive and behaves sanely if ever called
            // directly with `.gpu`.
            ranked = usages.sorted {
                let left = $0.gpuPercent ?? -1
                let right = $1.gpuPercent ?? -1
                if left == right { return $0.memoryBytes > $1.memoryBytes }
                return left > right
            }
        }

        var notes: [String] = []
        if elapsed <= 0 {
            notes.append(L("CPU percentages need a second sample; only memory is ranked so far."))
        }
        if current.unreadableCount > 0 {
            notes.append(
                L("%d processes are owned by another user (usually root) and are not readable without elevation.",
                  current.unreadableCount)
            )
        }

        return ProcessUsageReport(
            sortedBy: sortedBy,
            processes: Array(ranked.prefix(max(0, limit))),
            sampledProcessCount: current.samples.count,
            unreadableProcessCount: current.unreadableCount,
            notes: notes
        )
    }
}
