import SwiftTLA
import SwiftTLAMacros

/// A pump the app starts, whose process then runs for ever: no `send` after `start` would return.
@TLAModel
struct RunawayPump {
    private(set) var started = false
    private(set) var strokes = 0

    @Action mutating func start() throws {
        try #when(!started)
        started = true
    }

    @Process private static func run() async throws {
        while true {
            try await stroke()
        }
    }

    @Step private mutating func stroke() throws {
        try #when(started)
        strokes = (strokes + 1) % 3
    }
}

/// The same pump with a stroke count: each `start` runs three strokes and the pump stops.
@TLAModel
struct MeteredPump {
    private(set) var left = 0
    private(set) var strokes = 0

    @Action mutating func start() throws {
        try #when(left == 0)
        left = 3
    }

    @Process private static func run() async throws {
        while true {
            try await stroke()
        }
    }

    @Step private mutating func stroke() throws {
        try #when(left > 0)
        left -= 1
        strokes = (strokes + 1) % 2
    }

    @Invariant var bounded: Bool { left <= 3 }
}

/// Two processes, one of which can keep choosing to go round again: the running model picks at random, so a run
/// that keeps picking the loop never ends. The other process does not save it.
@TLAModel
struct CoinFlipper {
    private(set) var flipping = false
    private(set) var flips = 0
    private(set) var ticks = 0

    @Action mutating func flip() throws {
        try #when(!flipping)
        flipping = true
    }

    @Process private static func toss() async throws {
        while true {
            try await land()
        }
    }

    @Step private mutating func land() throws {
        try #when(flipping)
        let heads = try #oneOf([true, false])
        if heads { flipping = false }
        flips = (flips + 1) % 2
    }

    @Process private static func clock() async throws {
        while true {
            try await tick()
        }
    }

    @Step private mutating func tick() throws {
        try #when(flipping && ticks == 0)
        ticks = 1
    }
}

/// A pump with an input whose process runs from its start: its actor never finishes the run it takes when it is made.
@TLAModel
struct StartPump {
    private(set) var strokes = 0

    @Action mutating func reset() throws {
        strokes = 0
    }

    @Process private static func run() async throws {
        while true { try await stroke() }
    }

    @Step private mutating func stroke() {
        strokes = strokes == 2 ? 0 : strokes + 1
    }
}

/// A poll whose `false` answer changes nothing: the turn that reads it still uses the answer up, so the process asks
/// again.
@TLAModel
struct ServicePoll {
    protocol Probe: Sendable {
        func ready() async -> Bool
    }

    @Service @Fair var probe: any Probe
    private(set) var marks = 0

    @Action mutating func clear() throws {
        try #when(marks > 0)
        marks = 0
    }

    @Process private mutating func run() async throws {
        while true {
            if await probe.ready() {
                try await mark()
            }
        }
    }

    @Step private mutating func mark() {
        marks = marks == 0 ? 1 : 0
    }

    @Temporal var eventuallyMarked: TemporalProperty { .eventually(marks == 1) }
}
