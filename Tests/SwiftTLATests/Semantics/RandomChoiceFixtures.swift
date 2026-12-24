import SwiftTLA
import SwiftTLAMacros

/// Drives to one of five stops. Stop 3 is closed, so a run never takes it.
@TLAModel
struct RandomStop {
    @Outputs enum Output: Hashable, Sendable { case arrived(stop: Int) }

    private(set) var stop = 0

    @Action mutating func drive() throws {
        let next = try #oneOf(1...5)
        try #when(next != 3, "stop 3 is closed")
        stop = next
        outputs.arrived(stop: next)
    }
}

/// Picks from a collection that lists 1 twice, so 1 is twice as likely as 2, as with `randomElement()`.
@TLAModel
struct RepeatedPick {
    private(set) var value = 0

    @Action mutating func pick() throws {
        let picked = try #oneOf([1, 1, 2])
        value = picked
    }
}

/// A van whose process picks its own next stop each time it is called.
@TLAModel
struct RoamingVan {
    @Outputs enum Output: Hashable, Sendable { case arrived(stop: Int) }

    private(set) var called = false
    private(set) var stop = 0

    @Action mutating func call() throws {
        try #when(!called)
        called = true
    }

    @Process private static func run() async throws {
        while true {
            try await drive()
        }
    }

    @Step private mutating func drive() throws {
        try #when(called)
        let next = try #oneOf(1...5)
        called = false
        stop = next
        outputs.arrived(stop: next)
    }
}

/// A clock that may start at any hour: the app gets one at random unless it names one.
@TLAModel
struct RandomHour {
    private(set) var hour = #anyOf(1...12)

    @Action mutating func tick() {
        hour = hour % 12 + 1
    }
}

/// Every value of the `#oneOf` refuses, each for its own reason.
@TLAModel
struct ClosedRoad {
    private(set) var stop = 0

    @Action mutating func drive() throws {
        let next = try #oneOf(1...3)
        try #when(next != 1, "stop 1 is closed")
        try #when(next != 2, "stop 2 is closed")
        try #when(next != 3, "stop 3 is closed")
        stop = next
    }
}
