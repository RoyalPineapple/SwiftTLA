@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct SwiftHelperArgumentTests {
    @Test("A skipped helper call remains unevaluated")
    func evaluatesOnlyReachedCalls() throws {
        for action: SwiftHelperArgumentsModel.Action in [.success, .skipped] {
            var machine = try SwiftHelperArgumentsModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.result == 7)
        }
    }

    @Test("The rendered helper call guards eager arguments before entering its body")
    func renderedArgumentOrder() throws {
        let model = try compiledFixture(SwiftHelperArgumentsModel.self, in: "SwiftHelperArgumentFixtures.swift")
        let program = model.program
        let renderer = TLAEmitter(moduleName: program.moduleName, reservedNames: [], layout: program.layout,
            bindings: .init(binders: program.binderNames), operators: .init(), actions: program.behavior.actions,
            functions: program.functions)
        let action = try #require(program.behavior.actions.first { $0.declaration.name == "competingFailures" })
        let failures = try renderer.evaluationFailures(program[action.id].body, ordinal: 0).sites
        try #require(failures.count >= 2)
        guard case .overflow(.addition, _, _) = failures[0].payload, case .divisionByZero = failures[1].payload else {
            Issue.record("The resolved Swift helper call must evaluate its left argument before its right argument")
            return
        }
        #expect(failures[1].predicate.text.contains("ELSE FALSE"))
        let source = try model.render().tlaBundle.root.tla
        #expect(source.contains("LOCAL __SwiftTLACheckedCall"))
    }
}
