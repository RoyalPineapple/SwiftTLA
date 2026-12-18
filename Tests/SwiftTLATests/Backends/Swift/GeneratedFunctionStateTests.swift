import SwiftTLA
import SwiftTLAMacros
import Testing

struct GeneratedFunctionStateTests {
    @Test("a bound function mapping replaces typed state through generated transitions")
    func replacesFunctionState() throws {
        var machine = try GeneratedFunctionStateModel.Machine.makeMachine()
        #expect(machine.state.clock[.one] == 0)
        #expect(machine.state.clock[.two] == 0)

        try machine.send(.replace)
        #expect(machine.state.clock[.one] == 10)
        #expect(machine.state.clock[.two] == 20)
        let clock = try #require(TLAStateProjection.Token(validating: "clock"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: clock)
            == .function([.int(1): .int(10), .int(2): .int(20)]))
        #expect(try !machine.isEnabled(.replace))

        let graph = try ReachabilityGraph(
            initialMachines: GeneratedFunctionStateModel.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.transitions.count == 2)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 1)
        try compiledFixture(GeneratedFunctionStateModel.self, in: "GeneratedFunctionStateTests.swift").render().tlaBundle.validateDeclaredClosure()
    }
}

/// `replace` maps each key to a new value once; afterwards its guard is false.
@TLAModel
struct GeneratedFunctionStateModel {
    enum Key: Int, CaseIterable, FiniteTLAValueDomain {
        case one = 1, two = 2

        static let finiteValues = allCases
        static var defaultValue: Self { .one }
    }

    private(set) var clock: [Key: Int] = [Key.one: 0, Key.two: 0]

    @Action("replace") mutating func replace() throws {
        try require(clock[Key.one]! == 0)
        clock = Dictionary(uniqueKeysWithValues: Set(Key.allCases).map { key in (key, key == Key.one ? 10 : 20) })
    }
}
