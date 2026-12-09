import SwiftTLA
import SwiftTLAMacros

/// One-member set changes. `cursor` walks up and down so a long walk revisits every case.
@TLAModel
enum InPlaceSetSteps {
    struct State {
        var members: Set<Int>
        var cursor: Int
        var stride: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case insert
        case remove
        case removePresent
        case insertSum
        case rewind
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InPlaceSetSteps") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                members: .value(Set<Int>()),
                cursor: .oneOf(IntRange(0, through: 2)),
                stride: .oneOf(SetExpr<Int>.literal(1, 9223372036854775807)))

            Do(Action.insert) {
                Guard(state.cursor < 6)
                Assign(state.members, to: state.members.inserting(state.cursor))
                Assign(state.cursor, to: state.cursor + 1)
            }
            Do(Action.remove) {
                Assign(state.members, to: state.members.removing(state.cursor))
            }
            Do(Action.removePresent) {
                Guard(state.members.contains(state.cursor))
                Assign(state.members, to: state.members.removing(state.cursor))
            }
            Do(Action.insertSum) {
                Assign(state.members, to: state.members.inserting(state.cursor + state.stride))
            }
            Do(Action.rewind) {
                Guard(state.cursor > 0)
                Assign(state.cursor, to: state.cursor - 1)
            }
        }
    }
}
