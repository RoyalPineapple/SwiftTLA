import SwiftTLA
import SwiftTLAMacros

/// A sensor whose output carries its reading without a label: `case read(Int)`.
@TLAModel
struct UnlabeledSensor {
    @Outputs enum Output { case read(Int), pair(Int, Bool) }

    private(set) var reading = 0
    private(set) var done = false

    @Action mutating func sample() throws {
        try #when(reading < 2)
        reading += 1
        outputs.read(reading)
        done = reading == 2
        outputs.pair(reading, done)
    }
}

/// Keeps the last reading of an owned sensor and of a linked one. Both outputs arrive unlabeled.
@TLAModel
struct UnlabeledLog {
    @Owned private(set) var sensor = UnlabeledSensor()
    @Linked(capacity: 2) var remote = UnlabeledSensor()
    private(set) var last = 0
    private(set) var full = false
    private(set) var remoteLast = 0
    private(set) var asked = 0

    @Action mutating func sample() throws {
        try sensor.sample()
    }

    @Action mutating func sampleRemote() throws {
        try #when(asked < 2)
        asked += 1
        try $remote.send(.sample)
    }

    @Outputs(of: \Self.sensor)
    private mutating func heard(_ output: UnlabeledSensor.Output) throws {
        switch output {
        case .read(let value): last = value
        case .pair(_, let done): full = done
        }
    }

    @Outputs(of: \Self.$remote)
    private mutating func remoteHeard(_ output: UnlabeledSensor.Output) throws {
        switch output {
        case .read(let value): remoteLast = value
        case .pair: break
        }
    }

    @Invariant var lastIsTheReading: Bool { last == sensor.reading && full == (sensor.reading == 2) }
    @Invariant var remoteNeverPassesTwo: Bool { remoteLast <= 2 }
    @Reachable var remoteReadTwice: Bool { remoteLast == 2 }
}
