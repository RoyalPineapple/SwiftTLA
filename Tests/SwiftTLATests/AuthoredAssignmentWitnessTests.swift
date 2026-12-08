import SwiftTLA
import SwiftTLAMacros
import Testing

@TLAModel
private enum WitnessModel {
    struct State {
        var input = 1
        var output = 0
    }

    enum Action: String, CaseIterable, Sendable { case copy, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("copy") {
                Do(Action.copy) { state.output.set(state.input) }
            }
        }
    }
}

struct AuthoredAssignmentWitnessTests {
    @Test func rejectsChangedReadOnAuthoredState() throws {
        _ = try syntaxSpecification(WitnessModel.self, in: "AuthoredAssignmentWitnessTests.swift")

        typealias State = WitnessModel.State
        typealias Action = WitnessModel.Action
        func Algorithm(_ name: String, @AlgorithmBuilder _ body: () -> [AlgorithmElement]) -> SwiftTLA.Algorithm {
            let output = Var<Int>("output")
            return SwiftTLA.Algorithm(name) {
                Do(Action.copy) { Assign(output, to: output.expr) }
            }
        }
        let changed = #spec(State.self, actions: Action.self, named: "ChangedRead") { state in
            Algorithm("copy") {
                Do(Action.copy) { state.output.set(state.input) }
            }
        }
        do {
            _ = try changed.compile()
            Issue.record("The builder substituted output for the authored input read.")
        } catch {
            #expect(String(describing: error).contains("the runtime Algorithm builder produced a different source model"))
        }
    }
}
