import SwiftTLA
import SwiftTLAMacros

/// Two processes, each with its own `choice`, step from `idle` to `active`. The initial invariant selects starts by
/// the processes' positions as well as by state: process 1 already stands at `active`.
@TLAModel(named: "InvariantInitialStates")
struct InvariantInitialStatesModel {
    private(set) var value: Int = anyOf(0...1)
    // Each process's own choice, a PlusCal process variable: `choice[self] \in {0, 1}`.
    @Control private(set) var choice: [Int: Int] = anyOf(Dictionary.all(from: Set<Int>([1, 2]), to: Set<Int>([0, 1])))

    @Process("invariantInitialStates", label: "InvariantInitialStates")
    private static func run(@In(Set<Int>([1, 2])) process: Int) async throws {
        try await idle(process)
        try await active(process)
    }

    // Neither turn changes a variable; each only moves its process on.
    @Step private mutating func idle(_ process: Int) throws {
        try require(true)
    }

    @Step private mutating func active(_ process: Int) throws {
        try require(true)
    }

    @Initial @TLAName("AllowedInitial") @Invariant var allowedInitial: Bool { value == 1 && position[1] == .active }
}
