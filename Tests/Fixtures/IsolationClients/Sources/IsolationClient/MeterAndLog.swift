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

@Effects
enum MeterAndLogEffect: Hashable, Sendable {
    case recorded(previous: Int, last: Int)
}

/// The meter's two readings reach the log inside the tick, in the order they were sent. The log's `record` is also
/// an input of the model, and each record leaves the model as its own output.
@TLAModel(effects: MeterAndLogEffect.self)
struct MeterAndLog {
    @Owned private(set) var meter = Meter()
    @Owned private(set) var log = Log()

    @Action mutating func tick() throws {
        try meter.tick()
    }

    @Action mutating func record(@In(1...12) value: Int) {
        log.record(value: value)
    }

    @Outputs(of: \Self.meter)
    private mutating func meterSaid(_ output: MeterEffect) {
        switch output {
        case .reading(let value): log.record(value: value)
        }
    }

    @Outputs(of: \Self.log)
    private mutating func logSaid(_ output: LogEffect) {
        switch output {
        case .recorded(let previous, let last): effects.recorded(previous: previous, last: last)
        }
    }
}

enum MeterAndLogError: Error { case noReading }

@MainActor
public func recordMeterReadings() throws -> (delivered: (previous: Int, last: Int), external: (previous: Int, last: Int)) {
    var machine = try MeterAndLog.Machine.makeMachine()
    func latest(_ outputs: [MeterAndLog.Machine.Output]) throws -> (previous: Int, last: Int) {
        for output in outputs.reversed() {
            if case .recorded(let previous, let last) = output { return (previous, last) }
        }
        throw MeterAndLogError.noReading
    }
    let delivered = try latest(machine.send(.tick))
    let external = try latest(machine.send(.record(value: 5)))
    return (delivered, external)
}
