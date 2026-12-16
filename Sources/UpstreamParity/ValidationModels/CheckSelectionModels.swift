import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SelectedChecksModel {
    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SelectedChecks") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                value: .oneOf(SetExpr<Int>.literal(0, 1)))

            Algorithm("Advance") {
                Do(Action.advance, when: state.value == 0) {
                    Assign(state.value, to: 1)
                    Goto(Action.advance)
                }
            }
            let safe = Invariant("Safe") { state.value >= 0 }
            let initiallyZero = Invariant("InitiallyZero") { state.value == 0 }
            let reached = Reachable("Reached") { state.value == 1 }
            let staysZero = Always("StaysZero", state.value == 0)
            Validation("All") {}
                .expect(initiallyZero, .violated).expect(staysZero, .violated).expectDeadlock(.violated)
            let advancesFromZero = Expect(sending: .advance, from: .init(value: 0), toProduce: .init(value: 1))
            let rejectsAfterAdvance = Expect(sending: .advance, from: .init(value: 1), toFailWith: .noMatchingSuccessor)
            Validation("Selected") {}.checking(only: [safe, advancesFromZero, reached, rejectsAfterAdvance]).checkingDeadlock(false)
            Validation("graphOnly", label: "Graph only") {}.checking(only: []).checkingDeadlock(false)
        }
    }
}

@TLAModel(named: "UnselectedPredicate")
struct UnselectedPredicateModel {
    enum Location: String, CaseIterable { case wait; case done = "Done" }

    var divisor = 0
    @Control var pc: Location = .wait

    @Action("wait") mutating func wait() {
        require(pc == .wait && divisor < 0)
    }

    @Action("Terminating") mutating func terminating() {
        require(pc == .done)
    }

    @Invariant("UndefinedInvariant") var undefinedInvariant: Bool { 1 / divisor == 0 }
    @Reachable("UndefinedGoal") var undefinedGoal: Bool { 1 / divisor == 0 }
    @Temporal("UndefinedTemporal") var undefinedTemporal: TemporalProperty { .always(1 / divisor == 0) }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("graphOnly", label: "Graph only", checking: [], deadlock: nil)]
    }
}
