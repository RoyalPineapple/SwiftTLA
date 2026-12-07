import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SelectedRecordAction {
    struct Packet: Hashable, Sendable {
        let count: Int
        let ready: Bool

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.ready == rhs.ready }
        func hash(into hasher: inout Hasher) { hasher.combine(ready) }
    }

    struct State {
        var query: Packet
        var seen: Bool = false
    }

    enum Action: Hashable, Sendable {
        case write(packet: Packet)
        case probe
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SelectedRecordAction") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                query: .value(Packet(count: 3, ready: false)))

            let write = Do(Action.Label.write, over: SetExpr<Packet>.literal(Packet(count: 1, ready: false))) { packet in
                state.query.set(packet)
            }
            Do(Action.Label.probe) {
                Guard(write.isEnabled(for: state.query))
                state.seen.set(true)
            }
            Invariant("CanWrite") { write.isEnabled(for: state.query) }
        }
    }
}

@TLAModel
enum NestedSetActionDomain {
    struct Configuration {
        @TLADomain(IntRange(1, through: 3)) package let limit: Int
    }

    struct State {
        var value: Int = 0
    }

    enum Action: Hashable, Sendable {
        case select(item: Int)
        case reset
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "NestedSetActionDomain") { state, config in
            let base = IntRange(1, through: config.limit)
            let union4 = base.union(base).union(base).union(base).union(base)
            let union8 = union4.union(base).union(base).union(base).union(base)
            let union12 = union8.union(base).union(base).union(base).union(base)
            let union16 = union12.union(base).union(base).union(base).union(base)
            let union20 = union16.union(base).union(base).union(base).union(base)
            let union24 = union20.union(base).union(base).union(base).union(base)
            let low = IntRange(1, through: 2)
            let middle = IntRange(2, through: 2)
            let domain = union24.intersection(base).subtracting(low.subtracting(middle))
            Do(Action.Label.select, over: domain) { item in state.value.set(item) }
            Do(Action.Label.reset) { state.value.set(0) }
        }
    }
}
