import Testing
import SwiftTLA
@testable import SwiftTLACompiler

struct StructActionHelperTests {
    @Test("Repeated calls use the model scope and each reads the state left by earlier writes")
    func preservesCallOrderAndScope() throws {
        var machine = try ActionHelperMachine.Machine.makeMachine()
        try machine.send(.twice)
        #expect(machine.state == .init(input: 3, output: 13))
    }

    @Test("A helper's nondeterministic choice sees the action's preceding write")
    func preservesChoice() throws {
        let machine = try ActionHelperMachine.Machine.makeMachine()
        let successors = try machine.successors(for: .sample)
        let expected: Set<ActionHelperMachine.State> = [.init(input: 1, output: 1), .init(input: 1, output: 2)]
        #expect(Set(successors.map(\.state)) == expected)
    }

    @Test("Nested helpers retain distinct arguments captured after preceding writes and before helper writes")
    func capturesArgumentsAtTheCallSite() throws {
        var machine = try ActionHelperMachine.Machine.makeMachine()
        try machine.send(.relay)
        #expect(machine.state == .init(input: 13, output: 313))
    }

    @Test("An unused argument can overflow before the helper disables the step")
    func evaluatesUnusedArguments() throws {
        var machine = try ActionHelperMachine.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.send(.potentialOverflow)
        }
        #expect(machine.snapshot == before)
    }

    @Test("A helper preserves a concrete union alternative and a distinct scalar argument")
    func capturesUnionArgument() throws {
        var machine = try ActionHelperUnionMachine.Machine.makeMachine()
        try machine.send(.sign)
        #expect(machine.state == .init(count: 3, block: .second(.init(amount: 1)), signer: 5))
    }

    @Test("Cyclic, overloaded and shadowed helper calls are rejected", arguments: [
        ("helper()", "mutating func helper() { helper() }", "cannot call itself"),
        ("helper()", "mutating func helper() { other() }\nmutating func other() { self.helper() }", "cannot call itself"),
        ("helper()", "mutating func helper() { input += 1 }\nmutating func helper(_ n: Int) { input += n }", "single non-generic mutating helper"),
        ("let helper = 0\nhelper()", "mutating func helper() { input += 1 }", "shadows this model's helper"),
        ("helper(true)", "mutating func helper(_ n: Int) { input += n }", "declared label and type"),
        ("helper(2)", "mutating func helper(number: Int) { input += number }", "declared label and type"),
        ("helper(2)", "mutating func helper(_ n: Int = 0) { input += n }", "cannot be variadic, defaulted, or inout"),
        ("helper(2)", "mutating func helper(_ n: inout Int) { input += n }", "cannot be variadic, defaulted, or inout")
    ])
    func rejectsUnsupportedCalls(_ call: String, _ helpers: String, _ diagnostic: String) {
        let source = """
        @TLAModel struct InvalidActionHelper {
            var input = 0
            @Action("Run") mutating func run() {
                \(call)
            }
            \(helpers)
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "InvalidActionHelper")
            Issue.record("Expected the invalid helper call to fail")
        } catch {
            #expect(String(describing: error).contains(diagnostic))
        }
    }
}
