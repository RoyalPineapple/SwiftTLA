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
    static func scenarios() -> [CheckRequest<Machine>] {
        [
            .init("unexpectedDeadlock", label: "Unexpected deadlock", checking: []),
            .init("expectedDeadlock", label: "Expected deadlock", checking: [], deadlock: .violated)
        ]
    }
}

@TLAModel
struct InitialFailureWithSiblingModel {
    private(set) var divisor: Int = #anyOf(Set([0, 1]))
    private(set) var quotient: Int

    init() { quotient = 1 / divisor }

    @TLAName("algorithm") @Process private static func run() async throws {
        try await stay()
    }

    @TLAName("stay") @Step private mutating func stay() {}
}

extension InitialFailureWithSiblingModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [.init("validation", label: "Initial outcomes", checking: [])]
    }
}
