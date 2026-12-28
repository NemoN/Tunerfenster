import Darwin
import Foundation

@MainActor
final class PlaybackMetrics: ObservableObject {
    struct Point: Identifiable {
        let date: Date
        let pictures: UInt32
        let audio: UInt32
        let cpu: Double
        let memory: UInt64
        let recoveries: Int
        var id: Date { date }
    }

    private struct ProcessSample {
        let uptime = ProcessInfo.processInfo.systemUptime
        let cpu: Double
        let memory: UInt64
        init() {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func time(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
            cpu = time(usage.ru_utime) + time(usage.ru_stime)
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
                }
            }
            memory = result == KERN_SUCCESS ? info.resident_size : 0
        }
    }

    @Published var switchMS: Int?
    @Published private(set) var recent = [Point]()
    @Published private(set) var deadline: Date?
    @Published private(set) var test = [Point]()
    private var previous: (UUID, StreamStatistics, ProcessSample)?
    private var timer: Task<Void, Never>?

    nonisolated static func canPreload(busy: Int, total: Int, reserved: Int) -> Bool {
        total > 1 && max(0, busy - reserved) * 100 < total * 85
    }

    nonisolated static func cache(_ preferences: UserDefaults) -> Int {
        let value = preferences.integer(forKey: "networkBufferMS")
        return (250...10000).contains(value) ? value : 1000
    }

    func reset() {
        finish()
        recent = []
        previous = nil
    }

    func begin(hours: Int) {
        finish()
        test = []
        deadline = Date().addingTimeInterval(Double(hours) * 3600)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(hours * 3600)) } catch { return }
            self?.finish()
        }
    }

    func finish() {
        timer?.cancel()
        timer = nil
        deadline = nil
    }

    func observe(_ stats: StreamStatistics, revision: UUID, recoveries: Int) {
        let sample = ProcessSample()
        defer { previous = (revision, stats, sample) }
        guard let (last, old, process) = previous else { return }
        let seconds = sample.uptime - process.uptime
        guard seconds > 0 else { return }
        func delta(_ new: UInt32, _ old: UInt32) -> UInt32 {
            revision == last && new >= old ? new - old : new
        }
        let point = Point(date: Date(), pictures: delta(stats.lostPictures, old.lostPictures),
                          audio: delta(stats.lostAudioBuffers, old.lostAudioBuffers),
                          cpu: max(0, 100 * (sample.cpu - process.cpu) / seconds),
                          memory: sample.memory, recoveries: recoveries)
        recent.append(point)
        if recent.count > 90 { recent.removeFirst() }
        if let deadline, point.date <= deadline { test.append(point) }
    }

    var csv: String {
        "UTC,LostVideo,LostAudio,AppCPUPercent,AppRAMBytes,Recoveries\n" + test.map {
            "\($0.date.ISO8601Format()),\($0.pictures),\($0.audio),\($0.cpu),\($0.memory),\($0.recoveries)"
        }.joined(separator: "\n")
    }
}
