import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DeadlockScenarios {
    private(set) var value = 0

    @TLAName("blocked") @Process private static func run() async throws {
        while true { try await wait() }
    }

    @TLAName("wait") @Step private mutating func wait() throws { try #when(value < 0) }
}

extension DeadlockScenarios {
    static func scenarios() -> [CheckRequest<Subject>] {
        [
            .init("unexpectedDeadlock", label: "Unexpected deadlock", checking: []),
            .init("expectedDeadlock", label: "Expected deadlock", checking: [], deadlock: .violated)
        ]
    }
}

@TLAModel
struct TrappingSiblingModel {
    private(set) var divisor: Int = #anyOf(Set([0, 1]))
    private(set) var quotient: Int

    init() { quotient = 1 / divisor }

    @TLAName("algorithm") @Process private static func run() async throws {
        try await stay()
    }

    @TLAName("stay") @Step private mutating func stay() {}
}

/// Bind a finite, checked offer before entering the nonthrowing Swift initializer.
@TLAModel
struct InitialFailureWithSiblingModel {
    private(set) var divisor: Int = #anyOf(Set([0, 1]))
    private(set) var quotient: Int

    init() { quotient = #anyOf([1 / divisor]) }

    @Invariant var definedQuotient: Bool { quotient == 1 }

    @Action mutating func clear() throws {
        try #when(quotient > 0)
        quotient = 0
    }
}

extension InitialFailureWithSiblingModel {
    static func scenarios() -> [CheckRequest<Subject>] {
        [.init("validation", label: "Initial outcomes", checking: [.definedQuotient])]
    }
}
