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

/// Key updates on dictionaries whose keys or values are not `Int`.
@TLAModel
enum InPlaceDictionarySteps {
    struct State {
        var flags: [Bool: Int]
        var rows: [Int: Bool]
        var cursor: Int
        var stride: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case mark
        case markSum
        case toggle
        case probe
        case rewind
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InPlaceDictionarySteps") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                flags: .value([false: 0, true: 0]),
                rows: .value([0: false, 1: false, 2: false]),
                cursor: .oneOf(IntRange(0, through: 2)),
                stride: .oneOf(SetExpr<Int>.literal(1, 9223372036854775807)))

            Do(Action.mark) {
                Guard(state.cursor < 5)
                Assign(state.flags, to: state.flags.updating(state.cursor > 2, to: state.cursor))
                Assign(state.cursor, to: state.cursor + 1)
            }
            Do(Action.markSum) {
                Assign(state.flags, to: state.flags.updating(state.cursor > 1, to: state.cursor + state.stride))
            }
            // The key is absent once the cursor passes 2.
            Do(Action.toggle) {
                Assign(state.rows, to: state.rows.updating(state.cursor, to: state.cursor > 0))
            }
            // The replacement can overflow whether or not the key is present.
            Do(Action.probe) {
                Assign(state.rows, to: state.rows.updating(state.cursor, to: state.cursor + state.stride > 3))
            }
            Do(Action.rewind) {
                Guard(state.cursor > 0)
                Assign(state.cursor, to: state.cursor - 1)
            }
        }
    }
}
