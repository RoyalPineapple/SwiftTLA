import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct CheckingEffectsTests {
    @Test("A shared register guard captures both bindings of each branch")
    func readsTheSelectedBranchBindings() throws {
        let program = try CheckingEffectsFixture.branches.program()
        let action = try #require(program.behavior.actions.first)
        let plan = try #require(action.guardOutlining)
        #expect(plan.definitions.count == 1)
        #expect(Set(plan.calls.values.map(\.arguments)).count == 2)
        let tla = try program.renderModule().renderedModuleSource
        let definition = try #require(tla.split(separator: "\n").first { $0.hasPrefix("LOCAL __SwiftTLACheckingGuard") })
        #expect(definition.contains("TLCSet(0,"))
        let name = String(definition.dropFirst("LOCAL ".count).prefix { $0 != "(" })
        let transition = try #require(tla.split(separator: "\n").first { $0.hasPrefix("advance == ") })
        for call in plan.calls.values {
            let arguments = try call.arguments.map { try #require(program.binderNames[$0]) }
            #expect(transition.contains("\(name)(\(arguments.joined(separator: ", ")))"))
        }
    }

    @Test("The same checked register identities render as TLC get and set operations")
    func exportsRegisterOperations() throws {
        let program = try CheckingEffectsFixture.ordered.program()
        let module = try program.renderModule().renderedModuleSource
        #expect(module.contains("TLCGet(0)"))
        #expect(module.contains("TLCSet(0,"))
        #expect(module.contains("TLCGet(\"level\")"))
        #expect(program.layout.variables.map { $0.declaration.name } == ["value"])
    }
}
