import SwiftTLA
import SwiftTLAMacros

/// A model whose state holds one value of every leaf and container shape the evidence encoder writes,
/// without a dictionary over model values. Each step changes every shape.
@TLAModel(named: "EvidenceShapes")
struct EvidenceShapesModel {
    enum Color: CaseIterable {
        case red, green
    }

    struct Tick: Hashable, Sendable, FormalCollectionElement {
        let kind: String
        let at: Int
    }

    struct Mark: Hashable, Sendable, FormalCollectionElement {
        let kind: String
        let color: Color
        let seen: Bool
    }

    typealias Event = OneOf<Tick, Mark>

    private(set) var step = 0
    private(set) var flag = false
    private(set) var label: String = "start"
    private(set) var color: Color = .red
    private(set) var history: [Int] = []
    private(set) var pair: Pair<Int, Bool> = Pair(first: 0, second: false)
    private(set) var groups: Set<Set<Int>> = [[], [1]]
    private(set) var byIndex: [Int: Bool] = [1: false, 2: false]
    private(set) var byName: [String: Int] = ["a": 0, "b": 0]
    private(set) var events: Set<Event> = []
    private(set) var last: Event = .first(Tick(kind: "tick", at: 0))

    @Action("advance") mutating func advance() throws {
        try require(step < 3)
        step += 1
        flag = !flag
        label = flag ? "even" : "odd"
        history.append(step)
        pair = Pair(first: step, second: flag)
        groups.insert(Set((0...1).map { offset in step + offset * 7 }))
        byIndex = Dictionary(uniqueKeysWithValues: Set([1, step + 1]).map { index in (index, index == 1) })
        byName["a"] = step
        let tick = Event.first(Tick(kind: "tick", at: step))
        events.insert(tick)
        last = tick
    }

    @Action("paint") mutating func paint() throws {
        try require(step < 3 && color == .red)
        color = .green
        let mark = Event.second(Mark(kind: "mark", color: .green, seen: flag))
        events.insert(mark)
        last = mark
    }

    @Invariant("ShortHistory") var shortHistory: Bool { history.count < 2 }
    @Invariant("Unpainted") var unpainted: Bool { color == .red }
    @StateView("stepAndGroups") var stepAndGroups: Pair<Int, Set<Set<Int>>> { Pair(first: step, second: groups) }
    @StateView("parityAndEvents") var parityAndEvents: Pair<Int, Set<Event>> { Pair(first: step % 2, second: events) }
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
