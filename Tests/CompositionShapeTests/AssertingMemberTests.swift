@testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// A member whose one turn writes, then asserts on what it wrote: the assertion holds until the third turn.
@TLAModel
struct CountingAsserter {
    private(set) var count = 0

    @Process private static func run() async throws {
        while true { try await bump() }
    }

    @Step private mutating func bump() throws {
        try #when(count < 4)
        count += 1
        assert(count < 3)
    }
}

/// Its holder, with a part of its own: the member's turn is the holder's turn.
@TLAModel
struct HoldsAsserter {
    @Owned private(set) var asserter = CountingAsserter()
    private(set) var looked = false

    @Action mutating func look() throws {
        try #when(!looked)
        looked = true
    }
}

/// A model alone whose one turn writes, then asserts on what it wrote, and the assertion holds: a run to completion
/// takes the turn on the struct it holds.
@TLAModel
struct SoloTrueAsserter {
    private(set) var log: [Int] = []

    @Process private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        log.append(1)
        assert(log == [1])
    }
}

/// The same, with an assertion that fails.
@TLAModel
struct SoloFalseAsserter {
    private(set) var log: [Int] = []

    @Process private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        log.append(1)
        assert(log.isEmpty)
    }
}

/// The way people use `assert`: it guards the index the next line writes. Under the check, the turn runs on past a
/// false assertion, and the write traps.
@TLAModel
struct GuardedWrite {
    private(set) var slots: [Int] = [0, 0]
    private(set) var index = 0

    @Process private static func run() async throws {
        while true { try await write() }
    }

    @Step private mutating func write() {
        index += 1
        assert(index < slots.count)
        slots[index] = 1
    }
}

/// From the soundness review: an assert in a closure of the turn, which SwiftTLA does not read as an assertion. Built
/// without the gate's plugin, the model compiles; its second turn's closure assert is false.
@TLAModel
struct AssertInClosure {
    private(set) var xs: [Int] = [0]

    @Process private static func run() async throws {
        while true { try await go() }
    }

    @Step private mutating func go() throws {
        try #when(xs.count < 3)
        assert(xs.count < 10)
        xs = xs.map { v in assert(v < 1); return v + 1 } + [0]
    }
}

/// From the soundness review: a false assert in a plain action, which has no claim of its own.
@TLAModel
struct AssertInAction {
    private(set) var n = 0

    @Action mutating func up() throws {
        try #when(n < 3)
        n += 1
        assert(n < 3)
    }
}

/// From the soundness review: a nested type's plain `assert` finds the model's, and SwiftTLA does not read it either.
@TLAModel
struct AssertInNestedType {
    struct Box { static func f(_ value: Int) -> Int { assert(value < 2); return value } }
    private(set) var n = 0

    @Process private static func run() async throws {
        while true { try await go() }
    }

    @Step private mutating func go() throws {
        try #when(n < 3)
        assert(n < 10)
        n = Box.f(n) + 1
    }
}

@Suite("A member's turn that asserts runs in place, and a false assertion stops the program")
struct AssertingMemberTests {
    /// The turn is taken on the struct, not through the system machine: the member's machine has an in-place case for it.
    @Test func turnRunsInPlace() throws {
        var model = CountingAsserter()
        #expect(try CountingAsserter.Machine._authoredTurn(1, on: &model) == true)
        #expect(model.count == 1)
    }

    /// The holder's run takes two turns in place, where the assertion holds.
    @Test func trueAssertionsPass() {
        var model = HoldsAsserter()
        for _ in 0..<2 { #expect(model._turnList.contains { model._take($0) }) }
        #expect(model.asserter.count == 2)
    }

    #if os(macOS) || os(Linux)
    /// The third turn writes 3 and then asserts `count < 3`: the program stops there, in place, in every build.
    @Test func falseAssertionStops() async {
        await #expect(processExitsWith: .failure) {
            var model = HoldsAsserter()
            for _ in 0..<3 { _ = model._turnList.contains { model._take($0) } }
        }
    }

    /// A run to completion takes the asserting turn in place: the assertion holds, and the run ends.
    @Test func runToCompletionPassesATrueAssertion() throws {
        var machine = try SoloTrueAsserter.Machine.makeMachine()
        _ = try machine.runToCompletion(maximumSteps: 4)
        #expect(machine.state.log == [1])
    }

    /// Where the assertion is false, the run stops the program, where the machine path refused the step before.
    @Test func runToCompletionStopsAtAFalseAssertion() async {
        await #expect(processExitsWith: .failure) {
            var machine = try SoloFalseAsserter.Machine.makeMachine()
            _ = try? machine.runToCompletion(maximumSteps: 4)
        }
    }

    /// The check stops at `slots[2] = 1`, after the false assertion; the assertion was written out first, so the
    /// output names it as the cause.
    @Test func checkNamesTheAssertBeforeALaterTrap() async throws {
        let result = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = try ReachabilityGraph.check(initialMachines: GuardedWrite.Machine.initialMachines(), maximumStates: 8)
        }
        let output = String(decoding: result.standardErrorContent, as: UTF8.self)
        #expect(output.contains("SwiftTLA: assert failed at CompositionShapeTests/AssertingMemberTests.swift:"), "\(output)")
        let named = try #require(output.range(of: "SwiftTLA: assert failed"))
        let trapped = try #require(output.range(of: "Index out of range"))
        #expect(named.lowerBound < trapped.lowerBound)
    }

    /// The failure the check reports for a false assert that no claim checks: where it is, in this file.
    private func reportedAssert(_ check: () throws -> Void) throws -> String {
        do {
            try check()
        } catch {
            let text = "\(error)"
            #expect(text.contains("assert failed at CompositionShapeTests/AssertingMemberTests.swift:"), "\(text)")
            return text
        }
        Issue.record("The check passed")
        return ""
    }

    /// A false assert in a closure, which no claim knows, fails the check at its line rather than passing.
    @Test func closureAssertFailsTheCheck() throws {
        _ = try reportedAssert {
            _ = try ReachabilityGraph.check(initialMachines: AssertInClosure.Machine.initialMachines(), maximumStates: 16)
        }
    }

    /// The same for a nested type's assert.
    @Test func nestedTypeAssertFailsTheCheck() throws {
        _ = try reportedAssert {
            _ = try ReachabilityGraph.check(initialMachines: AssertInNestedType.Machine.initialMachines(), maximumStates: 16)
        }
    }

    /// A false assert in a plain action fails the check at its line, rather than stopping the checker.
    @Test func actionAssertFailsTheCheck() throws {
        let text = try reportedAssert {
            _ = try ReachabilityGraph.check(initialMachines: AssertInAction.Machine.initialMachines(), maximumStates: 16)
        }
        #expect(text.contains("up"), "\(text)")
    }

    /// An app that sends the action past its false assert stops there, on the machine's own path too.
    @Test func appStopsAtAFalseActionAssert() async {
        await #expect(processExitsWith: .failure) {
            var machine = try AssertInAction.Machine.makeMachine()
            for _ in 0..<3 { _ = try? machine.send(.up) }
        }
    }

    /// The check reports the assertion at the state the third turn starts from, as it does for the member alone.
    @Test func checkReportsTheAssertion() async {
        await #expect(processExitsWith: .success) {
            let result = try ReachabilityGraph.check(initialMachines: CountingAsserter.Machine.initialMachines(), maximumStates: 8)
            guard case .counterexample(let witness) = result else { preconditionFailure("expected a counterexample: \(result)") }
            precondition(witness.violations == [.invariant(.__pcal_assert_0)], "\(witness.violations)")
            precondition(witness.trace.count == 3, "\(witness.trace)")
        }
    }
    #endif
}
