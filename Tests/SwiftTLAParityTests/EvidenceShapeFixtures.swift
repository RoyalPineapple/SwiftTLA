import SwiftTLA
import SwiftTLAMacros

/// A model whose state holds one value of every leaf and container shape the evidence encoder writes,
/// without a dictionary over model values. Each step changes every shape.
@TLAModel
enum EvidenceShapesModel {
    enum Color: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case red, green
        static var defaultValue: Self { .red }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .constant(rawValue) }
    }

    struct Tick: Hashable, Sendable, FormalCollectionElement {
        let kind: FormalString
        let at: Int
    }

    struct Mark: Hashable, Sendable, FormalCollectionElement {
        let kind: FormalString
        let color: Color
        let seen: Bool
    }

    typealias Event = OneOf<Tick, Mark>

    struct State {
        var step: Int = 0
        var flag: Bool = false
        var label: FormalString = "start"
        var color: Color = Color.red
        var history: [Int] = [Int]()
        var pair: Pair<Int, Bool>
        var groups: Set<Set<Int>>
        var byIndex: [Int: Bool]
        var byName: [FormalString: Int]
        var events: FormalSet<Event>
        var last: Event
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case paint
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EvidenceShapes") { (scope: SpecificationScope) in
            let start = Event.first(Tick.expression(kind: Expr<FormalString>("tick"), at: 0))
            let state = State.initially(in: scope,
                pair: .value(Pair.literal(0, false)),
                groups: .value(Set<Set<Int>>([Set<Int>(), Set<Int>([1])])),
                byIndex: .value(Dictionary<Int, Bool>.mapping(over: Set<Int>([1, 2])) { _ in false }),
                byName: .value(Dictionary<FormalString, Int>.mapping(over: Set<FormalString>(["a", "b"])) { _ in 0 }),
                events: .value(FormalSet<Event>()),
                last: .value(start))
            Do(Action.advance) {
                Guard(state.step < 3)
                state.step.set(state.step + 1)
                state.flag.set(!state.flag)
                state.label.set(If(state.flag, then: Expr<FormalString>("even"), else: Expr<FormalString>("odd")))
                state.history.set(state.history.appending(state.step))
                state.pair.set(Pair.literal(state.step, state.flag))
                state.groups.set(state.groups.inserting(IntRange(0, through: 1).mapping { offset in state.step + offset * 7 }))
                state.byIndex.set(Dictionary<Int, Bool>.mapping(over: SetExpr<Int>.literal(1, state.step + 1)) { index in index == 1 })
                state.byName[Expr<FormalString>("a")].set(state.step)
                let tick = Event.first(Tick.expression(kind: Expr<FormalString>("tick"), at: state.step))
                state.events.set(state.events.inserting(tick))
                state.last.set(tick)
            }
            Do(Action.paint) {
                Guard(state.step < 3 && state.color == Color.red)
                state.color.set(Color.green)
                let mark = Event.second(Mark.expression(kind: Expr<FormalString>("mark"), color: Color.green, seen: state.flag))
                state.events.set(state.events.inserting(mark))
                state.last.set(mark)
            }
            Invariant("ShortHistory") { state.history.count < 2 }
            Invariant("Unpainted") { state.color == Color.red }
            StateView("stepAndGroups", Pair.literal(state.step, state.groups))
            StateView("parityAndEvents", Pair.literal(state.step % 2, state.events))
        }
    }
}

enum EvidenceShapesChecks {
    typealias Run = EvidenceShapesModel.Machine.ValidationScenario

    /// The complete state is the identity; both invariants fail on some states.
    static var complete: Run {
        .run("Complete", checking: [], expectingViolations: [.ShortHistory, .Unpainted])
    }

    /// A VIEW that is a tuple of two state variables, one of them a set of sets.
    static var tupleView: Run {
        .run("TupleView", checking: [], expectingViolations: [.ShortHistory], view: .stepAndGroups)
    }

    /// A VIEW evaluated to a pair of an integer and a set of a union of records, with an invariant failing under it.
    static var evaluatedView: Run {
        .run("EvaluatedView", checking: [], expectingViolations: [.Unpainted], view: .parityAndEvents)
    }
}
