import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum TypedParameterSelection {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: Hashable, Sendable {
        case choose(selection: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.choose, over: Set<Int>([1, 2])) { selection in
                Assign(state.result, to: selection + 1)
            }
        }
    }
}

@TLAModel(.fixture)
enum BoundOrderedAssignment {
    @_FixtureState struct State {
        var value: Int = 0
        var copied: Int = 0
    }

    enum Action: Hashable, Sendable {
        case select(member: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.select, over: Set<Int>([1, 2])) { member in
                Assign(state.value, to: member)
                Assign(state.copied, to: state.value)
            }
        }
    }
}

@TLAModel(.fixture)
enum CollectionParameterUpdates {
    enum Key: String, CaseIterable, FiniteTLAValueDomain {
        case first, second
        static var defaultValue: Self { .first }
        static let finiteValues = allCases
    }

    @_FixtureState struct State {
        var table: [Key: Int]
        var partial: [Key: Int] = [:]
        var sequence: ZeroBasedSequence<Int>
    }

    enum Action: Hashable, Sendable {
        case replace(key: Key, value: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                table: .value([Key.first: 0, Key.second: 0]),
                sequence: .value(ZeroBasedSequence<Int>.literal(0, 0)))

            Do(Action.Label.replace, over: Key.all, Set<Int>([1, 2])) { key, value in
                Assign(state.table, to: state.table.updating(key, to: value))
                let partial = state.partial.assuming(PartialFunction<Key, Int>.self)
                Assign(state.partial, to: partial.overriding(key, with: value).assuming(Dictionary<Key, Int>.self))
                Assign(state.sequence, to: state.sequence.updating(0.expr, to: value))
            }
        }
    }
}
