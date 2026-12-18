import SwiftTLA
import SwiftTLAMacros

@TLAEffects
enum MeterEffect: Hashable, Sendable {
    case reading(value: Int)
}

@TLAModel
struct MeterAndLog {
    @TLAModel(effects: MeterEffect.self)
    struct Meter {
        fileprivate(set) var sent: Bool = false

        @Action("tick") mutating func tick() throws {
            try require(!sent)
            sent = true
            effects.reading(value: 11)
            effects.reading(value: 12)
        }
    }

    @TLAModel
    struct Log {
        fileprivate(set) var previous: Int = 0
        fileprivate(set) var last: Int = 0

        @Action("record") mutating func record(@In(1...12) value: Int) {
            previous = last
            last = value
        }
    }

    @PairBuilder
    static func pair(meter: MachineInPair<Meter>, log: MachineInPair<Log>, link: PairLink) -> [any PairComponent] {
        Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
    }
}

@MainActor
public func recordMeterReadings() throws -> (delivered: (previous: Int, last: Int), external: (previous: Int, last: Int)) {
    var pair = try MeterAndLog.Machine.makeMachine()
    try pair.send(.meter(.tick))
    let delivered = pair.state.log

    try pair.send(.log(.record(value: 5)))
    let external = pair.state.log
    return ((delivered.previous, delivered.last), (external.previous, external.last))
}
