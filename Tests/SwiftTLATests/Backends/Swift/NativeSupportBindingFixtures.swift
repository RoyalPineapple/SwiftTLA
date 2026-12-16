import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

private extension Swift.Int {
    static var min: Swift.Int { -9 }
}

private extension SwiftTLA.TLAValue {
    static func int(_ value: Swift.Int) -> Self { .string("caller-int") }
}

private extension SwiftTLA.TLAStateProjection {
    init(validating entries: [Entry]) throws {
        throw TLAStateProjectionDiagnostic.invalidValue(path: "caller-constructor")
    }
}

private extension SwiftTLA._NativeMachineOperations {
    static func visitInitialBranch(
        _ visit: () throws -> Void,
        onEvaluationFailure: (NativeMachineEvaluationError) -> Void
    ) throws {}

    static func add(_ lhs: Swift.Int, _ rhs: Swift.Int) throws -> Swift.Int { -2 }
}

private func emptyInitialOutcomes<State: Sendable>() -> InitialEvaluationOutcomes<State> {
    .init(states: [], failures: [])
}

private extension InitialEvaluationOutcomes where State == NativeSupportBindingModel.Machine.Snapshot {
    var states: [State] { [] }

    init(states: [State], failures: [InitialEvaluationFailure]) {
        self = emptyInitialOutcomes()
    }
}

private extension NativeSupportBindingModel.Machine {
    static func _initialStates(_selectedInitial: State?) throws -> (
        states: [Snapshot], failures: [InitialEvaluationFailure], firstFailure: NativeMachineEvaluationError?
    ) { ([], [], nil) }

    static func _initialStates() throws -> InitialEvaluationOutcomes<Snapshot> {
        .init(states: [], failures: [])
    }

    static func _completedInitialStates() throws -> [Snapshot] { [] }

    static func _completedInitialStates(_selectedInitial: State?) throws -> [State] { [] }
}

private extension ArraySlice where Element == NativeSupportBindingModel.Machine.Snapshot {
    mutating func popFirst() -> Element? { nil }
}

private func || (lhs: Bool, rhs: @autoclosure () -> Bool) -> Bool { false }

private extension Array where Element == NativeMachineEvaluationError {
    var first: Element? { nil }
}

private extension Array where Element == NativeSupportBindingModel.Machine.Snapshot {
    func map<Result>(_ transform: (Element) throws -> Result) rethrows -> [Result] { [] }

    mutating func append(_ element: Element) {}
}

private extension Array {
    mutating func append(_ element: Element) {
        guard !(element is NativeSupportBindingModel.Machine.Snapshot) else { return }
        self += [element]
    }
}

private extension Array where Element: Sendable {
    mutating func append(_ element: Element) {
        guard !(element is NativeSupportBindingModel.Machine.Snapshot) else { return }
        self += [element]
    }
}

@TLAModel(.fixture)
enum NativeSupportBindingModel {

    private enum _NativeMachineOperations {
        static func add(_ lhs: Int, _ rhs: Int) throws -> Int { -1 }

        static func mergeUpdate<Value: Equatable & Sendable>(
            _ current: inout Value?, _ incoming: Value?
        ) -> Bool {
            SwiftTLA._NativeMachineOperations.mergeUpdate(&current, incoming)
        }
    }

    @_FixtureState struct State {
        var seed: Int = 0
        var count: Int
        var minimum: Int = -9_223_372_036_854_775_808
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case overflow
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NativeSupportBindingModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .value(State.initial(\.seed) + 1))
            Algorithm("algorithm", label: "NativeSupportBindingModel") {
                Do(Action.advance) {
                    Assign(state.count, to: state.count + 1)
                    Assign(state.minimum, to: state.minimum)
                }
                Do(Action.overflow) { Assign(state.count, to: state.count + 9_223_372_036_854_775_807) }
            }
        }
    }
}
