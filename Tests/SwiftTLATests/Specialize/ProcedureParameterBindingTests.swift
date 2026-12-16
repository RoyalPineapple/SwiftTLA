import SwiftTLA
import SwiftTLACompiler
import Testing

struct ProcedureParameterBindingTests {
    private enum Routine: String, CaseIterable, Sendable {
        case noInputs, oneInput, twoInputs, threeInputs, work
    }
    private enum Label: String, CaseIterable, Sendable { case execute }

    @Test("The procedure builder keeps parameter types, defaults and positional reads")
    func preservesTypedParameterSlots() throws {
        let algorithm = Algorithm("ProcedureBindings") {
            Procedure(Routine.work, parameters: Int.self, Bool.self, Int.self, String.self) { first, ready, second, name in
                Do(Label.execute) {
                    Assert(first.expr > second.expr)
                    Assert(ready.expr)
                    Assert(name.expr == "ready")
                    Return()
                }
            }
        }
        guard case .procedure(let procedure) = algorithm.model.components.first else {
            Issue.record("Expected a procedure declaration.")
            return
        }

        #expect(procedure.parameters.map(\.root) == ["parameter0", "parameter1", "parameter2", "parameter3"])
        #expect(procedure.parameters.map(\.swiftTypeName) == ["Int", "Bool", "Int", "String"])
        let expectedDefaults: [StateExpr] = [.int(0), .bool(false), .int(0), .value("".tlaValue)]
        #expect(procedure.parameters.map(\.initial) == expectedDefaults)

        let step = try #require(procedure.steps.first)
        let expectedStatements: [AlgorithmStatementModel] = [
            .assert(.greaterThan(.variable("parameter0"), .variable("parameter2"))),
            .assert(.variable("parameter1")),
            .assert(.equal(.variable("parameter3"), .value("ready".tlaValue))),
            .return
        ]
        #expect(step.statements == expectedStatements)
    }

    @Test("All shorter procedure factories preserve arity and Call retains its ordered inputs")
    func preservesShorterProceduresAndCallOperands() {
        let algorithm = Algorithm("ProcedureArities") {
            Procedure(Routine.noInputs) { Do(Label.execute) { Return() } }
            Procedure(Routine.oneInput, parameters: Bool.self) { ready in
                Do(Label.execute) {
                    Assert(ready.expr)
                    Return()
                }
            }
            Procedure(Routine.twoInputs, parameters: Int.self, Int.self) { first, second in
                Do(Label.execute) {
                    Assert(first.expr > second.expr)
                    Return()
                }
            }
            Procedure(Routine.threeInputs, parameters: Int.self, Bool.self, Int.self) { first, ready, second in
                Do(Label.execute) {
                    Assert(ready.expr)
                    Assert(first.expr > second.expr)
                    Return()
                }
            }
        }
        let parameters = algorithm.model.components.compactMap { component -> [AlgorithmProcedureParameterModel]? in
            guard case .procedure(let procedure) = component else { return nil }
            return procedure.parameters
        }
        let expectedTypes: [[String?]] = [[], ["Bool"], ["Int", "Int"], ["Int", "Bool", "Int"]]
        #expect(parameters.map { $0.map(\.swiftTypeName) } == expectedTypes)
        #expect(parameters.map { $0.map(\.root) } == [
            [], ["parameter0"], ["parameter0", "parameter1"], ["parameter0", "parameter1", "parameter2"]
        ])

        let step = Do(Label.execute) {
            Call(Routine.noInputs)
            Call(Routine.threeInputs, with: 9, true, 4)
        }
        let expectedCalls: [AlgorithmStatementModel] = [
            .call(target: "noInputs", arguments: []),
            .call(target: "threeInputs", arguments: [.int(9), .bool(true), .int(4)])
        ]
        #expect(step.model.statements == expectedCalls)
    }

    @Test("Authored procedures retain the parameter cap and require one binding per input",
          arguments: [
              ("Int.self, Bool.self, Int.self, String.self, Int.self", "first, ready, second, name, extra", "has arity 5"),
              ("Int.self, Bool.self, Int.self, String.self", "first, ready, second", "expected 4 typed parameter binding(s), found 3")
          ])
    func rejectsMalformedParameterList(types: String, bindings: String, expected: String) {
        let source = """
            enum ProcedureBindings {
                struct State { var count: Int = 0 }
                enum Routine: String, CaseIterable, Sendable { case work }
                enum Action: String, CaseIterable, Sendable { case start, execute, finish }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { state in
                        Algorithm("ProcedureBindings") {
                            Procedure(Routine.work, parameters: \(types)) { \(bindings) in
                                Do(Action.execute) { Return() }
                            }
                            Do(Action.start) { Call(Routine.work, with: 4, true, 2, "ready") }
                            Do(Action.finish) { Stop() }
                        }
                    }
                }
            }
            """
        do {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "ProcedureBindings")
            Issue.record("Expected the procedure parameter diagnostic.")
        } catch {
            #expect(String(describing: error).contains(expected))
        }
    }
}
