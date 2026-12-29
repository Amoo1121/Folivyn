// Reads process counters without accessing document contents.
// swift scripts/sample-resources.swift PID [seconds] > build/resources.json
import Darwin
import Foundation

struct Reading: Encodable {
    let elapsedSeconds: Double
    let footprintBytes: UInt64
    let lifetimePeakBytes: UInt64
    let userTicks: UInt64
    let systemTicks: UInt64
}

struct Summary: Encodable {
    let minimumMiB: Double
    let maximumMiB: Double
    let lifetimePeakMiB: Double
    let cpuSeconds: Double
    let singleCoreCPUPercent: Double
}

struct Report: Encodable {
    let pid: Int32
    let requestedSeconds: Int
    let startedUTC: String
    let nanosecondsPerTick: Double
    var processStartTicks: UInt64?
    var readings = [Reading]()
    var error: String?
    var summary: Summary?

    mutating func sample() {
        let origin = mach_absolute_time()
        for second in 0...requestedSeconds {
            if second > 0 {
                let deadline = origin + UInt64(Double(second) * 1e9 / nanosecondsPerTick)
                while mach_absolute_time() < deadline {
                    let status = mach_wait_until(deadline)
                    guard status == KERN_SUCCESS || status == KERN_ABORTED else {
                        error = "Could not schedule sample"
                        return
                    }
                }
            }
            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard status == 0 else { error = String(cString: strerror(errno)); return }
            if processStartTicks == nil { processStartTicks = usage.ri_proc_start_abstime }
            guard usage.ri_proc_exit_abstime == 0, usage.ri_proc_start_abstime == processStartTicks else {
                error = "Process exited or PID was reused"
                return
            }
            let elapsed = Double(mach_absolute_time() - origin) * nanosecondsPerTick / 1e9
            guard abs(elapsed - Double(second)) < 0.5 else {
                error = "Missed sampling deadline"
                return
            }
            readings.append(Reading(elapsedSeconds: elapsed, footprintBytes: usage.ri_phys_footprint,
                lifetimePeakBytes: usage.ri_lifetime_max_phys_footprint, userTicks: usage.ri_user_time,
                systemTicks: usage.ri_system_time))
        }
        guard let first = readings.first, let last = readings.last,
              last.userTicks >= first.userTicks, last.systemTicks >= first.systemTicks else {
            error = "Invalid process counters"
            return
        }
        let ticks = (last.userTicks - first.userTicks) + (last.systemTicks - first.systemTicks)
        let cpu = Double(ticks) * nanosecondsPerTick / 1e9
        let memory = readings.map { Double($0.footprintBytes) / 1_048_576 }
        summary = Summary(minimumMiB: memory.min()!, maximumMiB: memory.max()!,
            lifetimePeakMiB: Double(last.lifetimePeakBytes) / 1_048_576, cpuSeconds: cpu,
            singleCoreCPUPercent: 100 * cpu / (last.elapsedSeconds - first.elapsedSeconds))
    }
}

let args = CommandLine.arguments
guard (2...3).contains(args.count), let pid = Int32(args[1]), pid > 0,
      let seconds = Int(args.count == 3 ? args[2] : "60"), (1...3600).contains(seconds) else {
    FileHandle.standardError.write(Data("Usage: swift scripts/sample-resources.swift PID [seconds 1...3600]\n".utf8))
    exit(64)
}
var timebase = mach_timebase_info_data_t()
guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else { exit(70) }
var report = Report(pid: pid, requestedSeconds: seconds, startedUTC: ISO8601DateFormatter().string(from: Date()),
                    nanosecondsPerTick: Double(timebase.numer) / Double(timebase.denom))
report.sample()
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
FileHandle.standardOutput.write(try encoder.encode(report) + Data([10]))
if report.error != nil { exit(1) }
