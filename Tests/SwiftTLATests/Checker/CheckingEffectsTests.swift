import SwiftTLAExport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct CheckingEffectsTests {
    @Test("A shared register guard captures both bindings of each branch")
    func readsTheSelectedBranchBindings() throws {
        let program = try CheckingEffectsFixture.branches.program()
        let action = try #require(program.behavior.actions.first)
        let plan = try #require(action.guardOutlining)
        #expect(plan.definitions.count == 1)
        #expect(Set(plan.calls.values.map(\.arguments)).count == 2)
        let visits = try #require(program.layout.checkingRegisters.first)
        let definition = try #require(plan.definitions.first)
        #expect(definition.predicate.operation == .setCheckingRegister(visits.id))
        #expect(definition.parameters.count == 2)
        for (predicate, call) in plan.calls {
            #expect(call.definition == 0)
            #expect(predicate.operation == .setCheckingRegister(visits.id))
            let arguments = try call.arguments.map { try #require(program.binderNames[$0]) }
            #expect(Set(arguments).count == 2)
            #expect(bindings(in: predicate) == call.arguments)
        }
    }

    private func bindings(in expression: IRExpr) -> [BinderID] {
        if case .boundValue(let id) = expression.operation { return [id] }
        return expression.children.flatMap { bindings(in: $0) }
    }

    @Test("The resolved program keeps reads and writes of the same register distinct from the level")
    func resolvesRegisterOperations() throws {
        let program = try CheckingEffectsFixture.ordered.program()
        let visits = try #require(program.layout.checkingRegisters.first { $0.reference.name == "visits" })
        let observed = try #require(program.layout.checkingRegisters.first { $0.reference.name == "observedLevel" })
        #expect(visits.id.ordinal == 0)
        var roots: [IRExpr] = []
        program.visitExpressionRoots(observe: { _, _ in }) { root, _, _ in roots.append(root) }
        #expect(program.containsExpression(in: roots) { $0.operation == .checkingRegister(visits.id) })
        #expect(program.containsExpression(in: roots) { $0.operation == .setCheckingRegister(visits.id) })
        #expect(program.containsExpression(in: roots) {
            $0.operation == .setCheckingRegister(observed.id) && $0.children.first?.operation == .checkingLevel
        })
        #expect(program.layout.variables.map { $0.declaration.name } == ["value"])
    }

    @Test("Each comparison register uses its own TLC slot and records the first discovery level")
    func exportsRegisterOperations() throws {
        let model = try checkedModel(source: """
            @TLAModel struct SharedVisits {
                private(set) var visits: [String: Int] = [:]
                private(set) var observed: [String: Int] = [:]
                @Action mutating func note() {
                    visits["a"] = 1
                    observed["b"] = 1
                }
            }
            """, declaration: "SharedVisits")
        let fields = [("visits", "visits"), ("observed", "observed")]
        let module = try model.exportedForComparison(freezing: (fields: fields, goal: 1)).tla
        for slot in [2, 3] {
            #expect(module.contains("TLCGet(\(slot))"))
            #expect(module.contains("TLCSet(\(slot), 0)"))
            #expect(module.contains("TLCSet(\(slot), TLCGet(\"level\") + 1)"))
        }
        #expect(!module.contains("TLCSet(4,"))
    }
}
