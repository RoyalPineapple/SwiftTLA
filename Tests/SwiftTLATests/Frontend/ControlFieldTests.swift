import SwiftTLA
import SwiftTLACompiler
import Testing

struct ControlFieldTests {
    @Test("authored control stays in the snapshot and the refinement input")
    func separatesStateFromExecution() throws {
        typealias Machine = ControlFieldModel.Machine
        let initial = try Machine.makeMachine()
        let mapped = try Machine._machineForRefinement(.init(held: false, location: [1: .waiting, 2: .outside]),
                                                       configuration: .init())
        let selection = ControlFieldModel.State(held: false)
        #expect(try Machine.makeMachine(selection).snapshot == initial.snapshot)
        #expect(initial.state == selection)
        #expect(mapped.state == initial.state)
        #expect(mapped.snapshot != initial.snapshot)
        #expect(Set([initial.snapshot, mapped.snapshot]).count == 2)
        #expect(Set(ControlFieldModel.State.fieldIdentities.values.map(\.formalName)) == ["held"])
        #expect(try !initial.enabledActions().contains(.acquire(process: 1)))
        #expect(try mapped.enabledActions().contains(.acquire(process: 1)))

        var stepped = initial
        try stepped.send(.enter(process: 1))
        #expect(stepped.snapshot == mapped.snapshot)
        let token = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try stepped.formalProjection(of: stepped.snapshot).value(for: token)
            == .function([.int(1): .string("l1"), .int(2): .string("l0")]))
    }

    @Test("a configuration can initialize execution-only state")
    func initializesFromConfiguration() throws {
        typealias Machine = ConfiguredControlFieldModel.Machine
        let state = ConfiguredControlFieldModel.State(count: 0)
        let enabledConfiguration = ConfiguredControlFieldModel.Configuration(initiallyEnabled: true)
        var enabled = try Machine.makeMachine(state, configuration: enabledConfiguration)
        let disabled = try Machine.makeMachine(state, configuration: .init(initiallyEnabled: false))
        #expect(enabled.state == disabled.state)
        #expect(enabled.snapshot != disabled.snapshot)
        #expect(enabled.configuration == enabledConfiguration)
        #expect(try disabled.enabledActions().isEmpty)
        try enabled.send(.advance)
        #expect(enabled.state.count == 1)
        #expect(try enabled.enabledActions().isEmpty)
    }

    @Test("authored control keeps its source identity and formal name")
    func preservesFormalControl() throws {
        let model = try compiledFixture(ControlFieldModel.self, in: "ControlFieldFixtures.swift")
        let control = try #require(model.program.layout.variables.first { $0.formalName == "pc" })
        #expect(control.declaration.origin == .source)
        #expect(control.isControl)
        #expect(!control.exposesPublicState)
        let tla = try model.render().tlaBundle.tla
        #expect(tla.contains("VARIABLES held, pc"))
        for name in ["Enter", "Acquire"] {
            let layout = try #require(model.program.layout.actions.first { $0.declaration.name == name })
            let action = try #require(model.program.behavior.actions.first { $0.id == layout.id })
            #expect(action.bindings.map(\.sourceName) == ["process"])
            let binding = try #require(action.bindings.first)
            let parameter = try #require(model.program.binderNames[binding.binder])
            #expect(tla.contains("\(name)(\(parameter)) =="))
        }
    }
}
