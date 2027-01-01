import Testing
import enum SwiftTLAGateCore.GateRule
import SwiftTLA
@testable import SwiftTLACompiler

struct StructActionHelperTests {
    @Test("Repeated calls use the model scope and each reads the state left by earlier writes")
    func preservesCallOrderAndScope() throws {
        var machine = try ActionHelperMachine(configuredWith: .init())
        try machine.send(.twice)
        #expect(machine == .init(input: 3, output: 13))
    }

    @Test("A helper's nondeterministic choice sees the action's preceding write")
    func preservesChoice() throws {
        let machine = try ActionHelperMachine(configuredWith: .init())
        let successors = try machine.successors(for: .sample)
        let expected: Set<ActionHelperMachine> = [.init(input: 1, output: 1), .init(input: 1, output: 2)]
        #expect(Set(successors) == expected)
    }

    @Test("Nested helpers retain distinct arguments captured after preceding writes and before helper writes")
    func capturesArgumentsAtTheCallSite() throws {
        var machine = try ActionHelperMachine(configuredWith: .init())
        try machine.send(.relay)
        #expect(machine == .init(input: 13, output: 313))
    }

    @Test("A helper preserves a concrete union alternative and a distinct scalar argument")
    func capturesUnionArgument() throws {
        var machine = try ActionHelperUnionMachine(configuredWith: .init())
        try machine.send(.sign)
        #expect(machine == .init(count: 3, block: .second(.init(amount: 1)), signer: 5))
    }

    // The call is on line 4 and the helpers start on line 6.
    @Test("Cyclic, overloaded and mistyped helper calls are rejected", arguments: [
        ("helper()", "private mutating func helper() { helper() }", GateRefusal(.helperCycle, line: 6)),
        ("helper()", "private mutating func helper() { other() }\nprivate mutating func other() { self.helper() }",
         GateRefusal(.helperCycle, line: 7)),
        ("helper()", "private mutating func helper() { input += 1 }\nprivate mutating func helper(_ n: Int) { input += n }",
         GateRefusal(.mutatingHelperName, line: 7)),
        ("helper(true)", "private mutating func helper(_ n: Int) { input += n }", GateRefusal(.argumentType, line: 4)),
        ("helper(2)", "private mutating func helper(number: Int) { input += number }", GateRefusal(.argumentLabel, line: 4)),
        ("helper(2)", "private mutating func helper(_ n: Int = 0) { input += n }", GateRefusal(.helperParameterShape, line: 6)),
        ("helper(2)", "private mutating func helper(_ n: inout Int) { input += n }", GateRefusal(.helperParameterShape, line: 6))
    ])
    func rejectsUnsupportedCalls(_ call: String, _ helpers: String, _ refusal: GateRefusal) {
        let source = """
        @TLAModel struct InvalidActionHelper {
            private(set) var input = 0
            @TLAName("Run") @Action mutating func run() {
                \(call)
            }
            \(helpers)
        }
        """
        #expect(targetRefusals(in: source).first == refusal)
    }
}
