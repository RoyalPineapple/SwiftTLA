/// A state of `DrivenBell`, as far as it differs from state to state: the bell's rings and fades, and the rings
/// waiting in the inbox. Every process position is the same in each state.
struct DrivenState: Hashable, CustomStringConvertible {
    let rings: Int, faded: Int, waiting: Int
    init(_ rings: Int, _ faded: Int, _ waiting: Int) { (self.rings, self.faded, self.waiting) = (rings, faded, waiting) }
    var description: String { "(\(rings), \(faded), \(waiting))" }
}

struct DrivenEdge: Hashable {
    let from: DrivenState, step: String, to: DrivenState
    init(_ from: DrivenState, _ step: String, _ to: DrivenState) { (self.from, self.step, self.to) = (from, step, to) }
}

/// TLC's graph of the gate's `DrivenBell.tla` (typealias DrivenBell = AuthoredDriver<FadingBell>), from
/// `tlc2.TLC -dump dot,actionlabels` with the stock tla2tools.jar: 12 distinct states, 15 steps. Written down from
/// TLC's output, so the check compares against an independent reading.
enum DrivenBellTLC {
    static let edges: Set<DrivenEdge> = [
        DrivenEdge(DrivenState(0, 0, 0), "send", DrivenState(0, 0, 1)),
        DrivenEdge(DrivenState(0, 0, 1), "deliver", DrivenState(1, 0, 0)),
        DrivenEdge(DrivenState(1, 0, 0), "runTurn", DrivenState(1, 1, 0)),
        DrivenEdge(DrivenState(1, 0, 0), "send", DrivenState(1, 0, 1)),
        DrivenEdge(DrivenState(1, 0, 1), "deliver", DrivenState(2, 0, 0)),
        DrivenEdge(DrivenState(1, 0, 1), "runTurn", DrivenState(1, 1, 1)),
        DrivenEdge(DrivenState(1, 1, 0), "send", DrivenState(1, 1, 1)),
        DrivenEdge(DrivenState(1, 1, 1), "deliver", DrivenState(2, 1, 0)),
        DrivenEdge(DrivenState(2, 0, 0), "runTurn", DrivenState(2, 1, 0)),
        DrivenEdge(DrivenState(2, 0, 0), "send", DrivenState(2, 0, 1)),
        DrivenEdge(DrivenState(2, 0, 1), "runTurn", DrivenState(2, 1, 1)),
        DrivenEdge(DrivenState(2, 1, 0), "runTurn", DrivenState(2, 2, 0)),
        DrivenEdge(DrivenState(2, 1, 0), "send", DrivenState(2, 1, 1)),
        DrivenEdge(DrivenState(2, 1, 1), "runTurn", DrivenState(2, 2, 1)),
        DrivenEdge(DrivenState(2, 2, 0), "send", DrivenState(2, 2, 1)),
    ]
}
