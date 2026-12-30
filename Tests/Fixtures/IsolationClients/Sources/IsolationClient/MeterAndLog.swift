import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Meter {
    @Outputs
    enum Output: Hashable, Sendable {
        case reading(value: Int)
    }

    fileprivate(set) var sent: Bool = false

    @Action mutating func tick() throws {
        try #when(!sent)
        sent = true
        outputs.reading(value: 11)
        outputs.reading(value: 12)
    }
}

@TLAModel
struct Log {
    @Outputs
    enum Output: Hashable, Sendable {
        case recorded(previous: Int, last: Int)
    }

    fileprivate(set) var previous: Int = 0
    fileprivate(set) var last: Int = 0

    @Action mutating func record(@In(1...12) value: Int) {
        previous = last
        last = value
        outputs.recorded(previous: previous, last: last)
    }
}

/// The meter's two readings reach the log inside the tick, in the order they were sent. The log's `record` is also
/// an input of the model, and each record leaves the model as its own output.
@TLAModel
struct MeterAndLog {
    @Outputs
    enum Output: Hashable, Sendable {
        case recorded(previous: Int, last: Int)
    }

    @Owned private(set) var meter = Meter()
    @Owned private(set) var log = Log()

    @Action mutating func tick() throws {
        try meter.tick()
    }

    @Action mutating func record(@In(1...12) value: Int) {
        log.record(value: value)
    }

    @Outputs(of: \Self.meter)
    private mutating func meterSaid(_ output: Meter.Output) {
        switch output {
        case .reading(let value): log.record(value: value)
        }
    }

    @Outputs(of: \Self.log)
    private mutating func logSaid(_ output: Log.Output) {
        switch output {
        case .recorded(let previous, let last): outputs.recorded(previous: previous, last: last)
        }
    }
}

enum MeterAndLogError: Error { case noReading }

@MainActor
public func recordMeterReadings() throws -> (delivered: (previous: Int, last: Int), external: (previous: Int, last: Int)) {
    var machine = try _CheckedSubject<MeterAndLog>(configuredWith: .init())
    func latest(_ outputs: [_CheckedSubject<MeterAndLog>.Output]) throws -> (previous: Int, last: Int) {
        for output in outputs.reversed() {
            if case .recorded(let previous, let last) = output { return (previous, last) }
        }
        throw MeterAndLogError.noReading
    }
    let delivered = try latest(machine.send(.tick))
    let external = try latest(machine.send(.record(value: 5)))
    return (delivered, external)
}
