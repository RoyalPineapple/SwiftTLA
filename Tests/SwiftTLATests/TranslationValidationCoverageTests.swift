import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

@Suite("Translation validation coverage")
struct TranslationValidationCoverageTests {
    @Test("In-compiler translation checks account for every action they validate or leave unchecked")
    func translationChecksReportUncheckedActions() throws {
        let model = try CompiledModel(source: """
            @TLAModel
            enum EmptyThenWriteCoverage {
                struct State {
                    var x: Int = 0
                }

                enum Action: String, CaseIterable, Sendable {
                    case idle, advance, Terminating
                }

                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self, named: "EmptyThenWriteCoverage") { state in
                        Algorithm("EmptyThenWriteCoverage") {
                            Do(Action.idle) {}
                            Do(Action.advance) {
                                Assign(state.x, to: state.x + 1)
                                Assign(state.x, to: state.x + 1)
                            }
                        }
                    }
                }
            }
            """, declarationNamed: "EmptyThenWriteCoverage")
        let program = model.program
        let idle = try #require(program.layout.actions.first { $0.declaration.name == "idle" })
        let advance = try #require(program.layout.actions.first { $0.declaration.name == "advance" })

        let resolved = program.resolvedAssignmentValidation
        #expect(resolved.outcomes.count == program.behavior.actions.count)
        #expect(resolved.outcomes[advance.id] == .validated)
        #expect(resolved.uncheckedActions.contains(idle.id))
        #expect(resolved.summary
            == "validated \(resolved.validatedCount) of \(program.behavior.actions.count) actions")
        for action in program.behavior.actions where program.requiresOrderedIntOutput(action.id) {
            #expect(resolved.outcomes[action.id] == .validated)
        }

        let rendered = try program.renderModule().renderedActionValidation
        #expect(rendered.outcomes.count == program.layout.actions.count)
        #expect(rendered.outcomes[advance.id] == .validated)
    }
}
