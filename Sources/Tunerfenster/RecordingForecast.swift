import Foundation

struct PlanReception: Sendable {
    var inputs = [Input]()
    var channels = [Channel]()
    var choices = [StreamChoice]()

    func routes() -> [String: RecordingForecast.Route] {
        let services = Dictionary(grouping: choices, by: \.id)
        var routes = [String: RecordingForecast.Route]()
        for channel in channels {
            let options = (channel.services ?? []).flatMap { services[$0] ?? [] }
            var paths = [String: Set<String>]()
            for choice in options where choice.service.enabled != false {
                guard let mux = choice.service.multiplex_uuid ?? choice.multiplex?.uuid, !mux.isEmpty else { continue }
                paths[mux, default: []].formUnion(inputs.filter { choice.matches(input: $0) }.map(\.id))
            }
            if !paths.isEmpty { routes[channel.uuid] = .init(paths: paths) }
        }
        return routes
    }
}

struct RecordingForecast {
    struct Route: Equatable {
        let paths: [String: Set<String>]
        init(mux: String, inputs: Set<String>) { self.init(paths: [mux: inputs]) }
        init(paths: [String: Set<String>]) { self.paths = paths.filter { !$0.value.isEmpty } }
    }
    struct Slot: Identifiable {
        let item: SavedRecording
        let interval: DateInterval
        let channel: String
        var id: String { item.id }

        init?(_ item: SavedRecording) {
            guard let from = item.start, let to = item.stop, from.isFinite, to.isFinite, to > from else { return nil }
            let start = item.start_real.flatMap { $0 > 0 && $0 <= from ? $0 : nil } ??
                from - Double(max(0, item.start_extra ?? 0)) * 60
            let end = item.stop_real.flatMap { $0 >= to ? $0 : nil } ??
                to + Double(max(0, item.stop_extra ?? 0)) * 60
            self.item = item
            channel = item.channel ?? ""
            interval = DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
        }
    }

    let slots: [Slot]
    var conflicts = Set<String>()
    var unknown = Set<String>()
    var bytes: Int64 = 0

    init(_ recordings: [SavedRecording], routes: [String: Route], now: Date, megabits: Double, history: [SavedRecording] = []) {
        slots = recordings.compactMap(Slot.init).filter { $0.interval.end > now }
            .sorted { $0.interval.start < $1.interval.start }
        var active = [Slot]()
        var estimate = 0.0
        let rates = Self.channelRates(history)
        let inputs = routes.mapValues { Set($0.paths.values.joined()) }
        for slot in slots {
            let start = max(now, slot.interval.start)
            estimate += slot.interval.end.timeIntervalSince(start) * (rates[slot.channel] ?? max(0, megabits))
            active.removeAll { $0.interval.end <= start }
            guard let route = routes[slot.channel], !route.paths.isEmpty else { unknown.insert(slot.id); continue }
            active.append(slot)
            // A new timer can affect only its connected set of tuners. An
            // unrelated satellite conflict must not block a cable recording.
            var related = inputs[slot.channel] ?? []
            var pending = Array(active.dropLast())
            var component = [slot]
            while let index = pending.firstIndex(where: { !related.isDisjoint(with: inputs[$0.channel] ?? []) }) {
                let other = pending.remove(at: index)
                related.formUnion(inputs[other.channel] ?? [])
                component.append(other)
            }
            if let possible = Self.canReceive(component.compactMap { routes[$0.channel] }) {
                if !possible { conflicts.formUnion(component.map(\.id)) }
            } else { unknown.formUnion(component.map(\.id)) }
        }
        bytes = Int64(min(9e18, estimate * 125_000))
    }

    static func channelRates(_ history: [SavedRecording]) -> [String: Double] {
        var samples = [String: [Double]]()
        for item in history where !item.isRunning && !item.hasError {
            guard let channel = item.channel, let size = item.filesize, size > 0 else { continue }
            let seconds = item.recordedDuration
            guard seconds >= 30 else { continue }
            let rate = Double(size) / seconds / 125_000
            if (0.01...500).contains(rate) { samples[channel, default: []].append(rate) }
        }
        return samples.mapValues { $0.sorted()[$0.count / 2] }
    }

    // Branch only on different services. Matching the chosen multiplexes is
    // polynomial. An exhausted budget is inconclusive, never a false warning.
    static func canReceive(_ routes: [Route]) -> Bool? {
        let jobs = routes.sorted { $0.paths.count < $1.paths.count }
        var budget = 8192
        func search(_ index: Int, _ assigned: [String: Set<String>]) -> Bool? {
            guard index < jobs.count else { return true }
            guard budget > 0 else { return nil }
            budget -= 1
            let paths = jobs[index].paths
            let names = paths.keys.sorted { (assigned[$0] == nil ? 1 : 0, $0) < (assigned[$1] == nil ? 1 : 0, $1) }
            for name in names {
                guard let candidates = paths[name] else { continue }
                var next = assigned
                next[name] = assigned[name]?.intersection(candidates) ?? candidates
                if canAssign(Array(next.values)) {
                    guard let success = search(index + 1, next) else { return nil }
                    if success { return true }
                }
            }
            return false
        }
        return search(0, [:])
    }

    // One compatible input per distinct mux, allowing an earlier choice to move.
    static func canAssign(_ candidates: [Set<String>]) -> Bool {
        var assigned = [String: Int]()
        func place(_ job: Int, _ seen: inout Set<String>) -> Bool {
            for input in candidates[job] where seen.insert(input).inserted {
                if let other = assigned[input], !place(other, &seen) { continue }
                assigned[input] = job
                return true
            }
            return false
        }
        for job in candidates.indices {
            var seen = Set<String>()
            if !place(job, &seen) { return false }
        }
        return true
    }
}
