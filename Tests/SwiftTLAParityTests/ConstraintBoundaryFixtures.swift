import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConstraintReachabilityCounter {
    var count = 0

    @Process("counter", label: "Counter") static func run() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") mutating func advance() { count += 1 }
    @Constraint var admitted: Bool { count < 2 }
    @Reachable("excluded") var excluded: Bool { count == 2 }
}

@TLAModel
struct ConstraintBoundaryCounter {
    @TLADomain(IntRange(2, through: 3)) let safetyLimit: Int
    var count = 0

    @Process("counter", label: "Counter") static func run() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") mutating func advance() { count += 1 }
    @Constraint var admitted: Bool { count < 2 }
    @Invariant("Bounded") var bounded: Bool { count < safetyLimit }
}

@TLAModel
struct ConstraintInitialCounter {
    var count: Int = anyOf(0...2)

    @Process("counter", label: "Counter") static func run() async throws {
        while true { try await stay() }
    }

    @TLAName("stay") mutating func stay() {}
    @Constraint var admitted: Bool { count < 2 }
    @Invariant("Bounded") var bounded: Bool { count < 2 }
}
