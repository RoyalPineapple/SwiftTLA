import CompilerFixtures
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

private extension SwiftTLA.TLAStateProjection.Token {
    init?(validating identifier: Swift.String) {
        let compiled = try! InitialFailureOrderModel.Machine.initialOutcomes()
        self = try! compiled.failures[0].formalBindingsBeforeFailure().entries[0].token
    }
}

private extension SwiftTLA.TLAValue {
    static func string(_ value: Swift.String) -> Self { .int(-9) }
}

private extension SwiftTLA.TLAStateProjection.Entry {
    init(token: TLAStateProjection.Token, value: TLAValue) {
        let compiled = try! InitialFailureOrderModel.Machine.initialOutcomes()
        self = try! compiled.failures[0].formalBindingsBeforeFailure().entries[0]
    }
}

private extension SwiftTLA.InitialEvaluationFailure {
    init(site: Site, failure: NativeMachineEvaluationError,
         projectingBefore: @escaping @Sendable () throws -> TLAStateProjection) {
        let compiled = try! InitialFailureOrderModel.Machine.initialOutcomes()
        self = compiled.failures[0]
    }
}

private extension Array where Element == SwiftTLA.TLAStateProjection.Token {
    subscript(position: Int) -> Element {
        self.dropFirst(count - 1 - position).first!
    }
}

private extension Optional where Wrapped == Int {
    func map(_ transform: (Int) -> SwiftTLA.InitialEvaluationFailure.Site)
        -> SwiftTLA.InitialEvaluationFailure.Site? { nil }
}

@TLAModel(.fixture)
enum DependentDivisionInitialModel {
    @_FixtureState struct State {
        var divisor: Int
        var quotient: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                divisor: .oneOf(SetExpr<Int>.literal(0, 1)),
                quotient: .value(1 / State.initial(\.divisor)))
            Algorithm("algorithm", label: "DependentDivisionInitial") {
                Do(Action.stay) { Assign(state.quotient, to: state.quotient) }
            }
        }
    }
}

@TLAModel(.fixture)
enum SelectedInitialInvariantFailureModel {
    @_FixtureState struct State {
        var divisor: Int
        var quotient: Int = 1
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                divisor: .oneOf(SetExpr<Int>.literal(0, 1)))

            Algorithm("algorithm", label: "SelectedInitialInvariantFailure") {
                Do(Action.stay) { Assign(state.quotient, to: state.quotient) }
                let Allowed = Invariant { state.quotient == 1 / state.divisor }
                InitialStates(satisfying: Allowed)
            }

        }
    }
}

@TLAModel(.fixture)
enum InitialFailureOrderModel {
    @_FixtureState struct State {
        var divisor: Int
        var quotient: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                divisor: .oneOf(SetExpr<Int>.literal(0, 1)),
                quotient: .value(1 / (1 - State.initial(\.divisor))))

            Algorithm("algorithm", label: "InitialFailureOrder") {
                Do(Action.stay) { Assign(state.quotient, to: state.quotient) }
                let Allowed = Invariant { state.quotient == 1.modulo(state.divisor - 1) }
                InitialStates(satisfying: Allowed)
            }

        }
    }
}

@TLAModel(.fixture)
enum DependentFunctionReadInitialModel {
    @_FixtureState struct State {
        var table: [Int: Int]
        var key: Int
        var result: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                table: .value([0: 42]),
                key: .oneOf(SetExpr<Int>.literal(0, 1)),
                result: .value(State.initial(\.table)[State.initial(\.key)]))
            Algorithm("algorithm", label: "DependentFunctionReadInitial") {
                Do(Action.stay) { Assign(state.result, to: state.result) }
            }
        }
    }
}
