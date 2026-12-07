import SwiftUI

/// VLC's input byte counters represent stream payload, not network overhead.
struct StreamThroughputSampler {
    struct Counter {
        let bytes: UInt32
        let time: TimeInterval
    }

    private var previous: [UUID: Counter] = [:]

    mutating func update(_ counters: [UUID: Counter]) -> Double {
        defer { previous = counters }
        return counters.reduce(0.0) { total, entry in
            let counter = entry.value
            guard let old = previous[entry.key], counter.time > old.time else { return total }
            return total + Double(counter.bytes &- old.bytes) * 8 / (counter.time - old.time) / 1_000_000
        }
    }
}

struct StreamThroughputView: View {
    @ObservedObject var fleet: ServerFleet
    @State private var megabitsPerSecond = 0.0

    var body: some View {
        Text(L10n.text("streamThroughput", L10n.decimal(megabitsPerSecond)))
            .lineLimit(1)
            .fixedSize()
            .help(L10n.text("streamThroughputHelp"))
            .task {
                var sampler = StreamThroughputSampler()
                while !Task.isCancelled {
                    var counters = [UUID: StreamThroughputSampler.Counter]()
                    var hlsMbps = 0.0
                    for node in fleet.nodes {
                        for player in node.monitor.streamPlayers {
                            if let rate = player.hlsInputMbps {
                                hlsMbps += rate
                            } else if let sample = player.sampleNetworkThroughput() {
                                counters[sample.revision] = sample.counter
                            }
                        }
                    }
                    megabitsPerSecond = hlsMbps + sampler.update(counters)
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
    }
}
