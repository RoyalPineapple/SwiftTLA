import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConstraintReachabilityCounter {
    private(set) var count = 0

    @Process("counter", label: "Counter") private static func run() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") private mutating func advance() { count += 1 }
    @Constraint var admitted: Bool { count < 2 }
    @Reachable var excluded: Bool { count == 2 }
}

@TLAModel
struct ConstraintBoundaryCounter {
    @TLADomain(IntRange(2, through: 3)) let safetyLimit: Int
    private(set) var count = 0

    @Process("counter", label: "Counter") private static func run() async throws {
        while true { try await advance() }
    }

    @TLAName("advance") private mutating func advance() { count += 1 }
    @Constraint var admitted: Bool { count < 2 }
    @TLAName("Bounded") @Invariant var bounded: Bool { count < safetyLimit }
}

@TLAModel
struct ConstraintInitialCounter {
    private(set) var count: Int = anyOf(0...2)

    @Process("counter", label: "Counter") private static func run() async throws {
        while true { try await stay() }
    }

    @TLAName("stay") private mutating func stay() {}
    @Constraint var admitted: Bool { count < 2 }
    @TLAName("Bounded") @Invariant var bounded: Bool { count < 2 }
}
