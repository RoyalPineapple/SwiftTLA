import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum CheckedViewInvariantMachine {

    struct Entry: Hashable, Sendable { let id: Int; let limit: Int }
    typealias Slot = OneOf<Int, Entry>

    @_FixtureState struct State {
        var slot: OneOf<Int, Entry>
    }

    enum Action: String, CaseIterable, Sendable {
        case replace
        case zero
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedViewInvariantMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                slot: .value(Slot.second(Entry.expression(id: 1, limit: 2))))

            Do(Action.replace) { state.slot.set(Slot.first(0)) }
            Do(Action.zero) { state.slot.set(Slot.second(Entry.expression(id: 0, limit: 2))) }
            Invariant("WithinLimit") {
                state.slot.expr.assuming(Entry.self).id == 1 && state.slot.expr.assuming(Entry.self).limit == 2
            }
            Invariant("ShortCircuit") {
                state.slot.expr == Slot.first(0) || state.slot.expr.assuming(Entry.self).limit == 2
            }
            Invariant("EarlierFailure") {
                5 / (state.slot.expr.assuming(Entry.self).id) == 5 && state.slot.expr.assuming(Entry.self).limit == 2
            }
        }
    }
}
