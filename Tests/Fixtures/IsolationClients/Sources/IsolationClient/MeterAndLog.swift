import SwiftTLA
import SwiftTLAMacros

@Effects
enum MeterEffect: Hashable, Sendable {
    case reading(value: Int)
}

@Effects
enum LogEffect: Hashable, Sendable {
    case recorded(previous: Int, last: Int)
}

@TLAModel(effects: MeterEffect.self)
struct Meter {
    fileprivate(set) var sent: Bool = false

    @Action mutating func tick() throws {
        try #when(!sent)
        sent = true
        effects.reading(value: 11)
        effects.reading(value: 12)
    }
}

@TLAModel(effects: LogEffect.self)
struct Log {
    fileprivate(set) var previous: Int = 0
    fileprivate(set) var last: Int = 0

    @Action mutating func record(@In(1...12) value: Int) {
        previous = last
        last = value
        effects.recorded(previous: previous, last: last)
    }
}

/// The meter's two readings wait on one wire and arrive at the log in the order they were sent. The log's `record`
/// is also an input of its own.
@TLAModel
struct MeterAndLog {
    @Child private(set) var meter = Meter()
    @Child private(set) var log = Log()

    @Wiring var wires: Wires<Self> {
        Wire(\.meter, .reading, to: \.log, Log.Action.Delivery.record, capacity: 2)
        Passthrough(\.meter, .tick)
        Passthrough(\.log, .record)
        Passthrough(\.log, .recorded)
    }
}

enum MeterAndLogError: Error { case noReading }

@MainActor
public func recordMeterReadings() throws -> (delivered: (previous: Int, last: Int), external: (previous: Int, last: Int)) {
    var machine = try MeterAndLog.Machine.makeMachine()
    func latest(_ outputs: [MeterAndLog.Machine.Output]) throws -> (previous: Int, last: Int) {
        for output in outputs.reversed() {
            if case .recorded(let values) = output { return (values.0, values.1) }
        }
        throw MeterAndLogError.noReading
    }
    let delivered = try latest(machine.send(.tick))
    let external = try latest(machine.send(.record(value: 5)))
    return (delivered, external)
}
