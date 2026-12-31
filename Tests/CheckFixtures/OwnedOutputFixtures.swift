import SwiftTLA
import SwiftTLAMacros

/// An output that carries a value: each reading arrives in the `@Outputs` method, which records it in the log. The
/// queue holds two readings, so both may wait at once, in the order they were sent.
@TLAModel
struct MeteredLog {
    @Owned private(set) var meter = ReadingMeter()
    @Owned private(set) var log = ReadingLog()

    @Action mutating func tick() throws {
        try meter.tick()
    }

    @Outputs(of: \Self.meter)
    private mutating func meterSaid(_ output: ReadingMeter.Output) {
        switch output {
        case .reading(let value): log.record(value: value)
        }
    }

    @Reachable var bothRecorded: Bool { log.last == 2 && log.total == 3 }
    @Invariant var inOrder: Bool { log.total != 2 }
}

/// An output the model drops on purpose: the splitter's `bothBack` leaves no output and waits in no queue.
@TLAModel
struct QuietSplit {
    @Owned private(set) var splitter = Splitter()
    @Owned private(set) var left = Echo()
    @Owned private(set) var right = Echo()

    @Action mutating func split() throws {
        try splitter.split()
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: Splitter.Output) {
        switch output {
        case .left: left.hear()
        case .right: right.hear()
        case .bothBack: break
        }
    }

    @Outputs(of: \Self.left)
    private mutating func leftSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }
}
