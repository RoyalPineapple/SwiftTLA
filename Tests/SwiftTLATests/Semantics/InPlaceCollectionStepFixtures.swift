import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// One-member set changes. `cursor` walks up and down so a long walk revisits every case.
@TLAModel
struct InPlaceSetSteps {
    var members: Set<Int> = Set<Int>([])
    var cursor: Int = oneOf(0...2)
    var stride: Int = oneOf(Set<Int>([1, 9223372036854775807]))

    @Action("insert") mutating func insert() {
        require(cursor < 6)
        members.insert(cursor)
        cursor = cursor + 1
    }

    @Action("remove") mutating func remove() { members.remove(cursor) }

    @Action("removePresent") mutating func removePresent() {
        require(members.contains(cursor))
        members.remove(cursor)
    }

    @Action("insertSum") mutating func insertSum() { members.insert(cursor + stride) }

    @Action("rewind") mutating func rewind() {
        require(cursor > 0)
        cursor = cursor - 1
    }
}

/// Key updates on dictionaries whose keys or values are not `Int`.
@TLAModel(.fixture)
enum InPlaceDictionarySteps {
    @_FixtureState struct State {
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

/// Two collection writes in one step, with a scalar write beside them.
@TLAModel(.fixture)
enum InPlacePairedSteps {
    @_FixtureState struct State {
        var members: Set<Int>
        var counts: [Int: Int]
        var log: [Int]
        var cursor: Int
        var stride: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case record
        case retire
        case recordSum
        case rewind
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InPlacePairedSteps") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                members: .value(Set<Int>()),
                counts: .value([0: 0, 1: 0, 2: 0]),
                log: .value([Int]([0])),
                cursor: .oneOf(IntRange(0, through: 2)),
                stride: .oneOf(SetExpr<Int>.literal(1, 9223372036854775807)))

            Do(Action.record) {
                Guard(state.cursor < 6)
                Assign(state.members, to: state.members.inserting(state.cursor))
                Assign(state.counts, to: state.counts.updating(state.cursor, to: state.cursor + 1))
                Assign(state.cursor, to: state.cursor + 1)
            }
            Do(Action.retire) {
                Guard(state.members.contains(state.cursor))
                Assign(state.members, to: state.members.removing(state.cursor))
                Assign(state.log, to: state.log.appending(state.cursor))
            }
            // The sum is evaluated first, the division second; either can fail.
            Do(Action.recordSum) {
                Assign(state.members, to: state.members.inserting(state.cursor + state.stride))
                Assign(state.counts, to: state.counts.updating(state.cursor, to: 1 / state.cursor))
            }
            Do(Action.rewind) {
                Guard(state.cursor > 0)
                Assign(state.cursor, to: state.cursor - 1)
            }
        }
    }
}

/// Steps whose operands come from the action's payload.
@TLAModel(.fixture)
enum InPlacePayloadSteps {
    @_FixtureState struct State {
        var members: Set<Int>
        var counts: [Int: Int]
        var stride: Int
    }

    enum Action: Hashable, Sendable {
        case put(value: Int)
        case take(value: Int)
        case tally(key: Int, amount: Int)
        case putSum(value: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InPlacePayloadSteps") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                members: .value(Set<Int>()),
                counts: .value([0: 0, 1: 0]),
                stride: .oneOf(SetExpr<Int>.literal(1, 9223372036854775807)))

            Do(Action.Label.put, over: IntRange(0, through: 3)) { value in
                Assign(state.members, to: state.members.inserting(value))
            }
            Do(Action.Label.take, over: IntRange(0, through: 3)) { value in
                Guard(state.members.contains(value))
                Assign(state.members, to: state.members.removing(value))
            }
            // Key 2 is in the action's domain and absent from the dictionary.
            Do(Action.Label.tally, over: IntRange(0, through: 2), Set<Int>([1, 2])) { key, amount in
                Assign(state.counts, to: state.counts.updating(key, to: amount))
            }
            Do(Action.Label.putSum, over: IntRange(0, through: 3)) { value in
                Assign(state.members, to: state.members.inserting(state.stride + value))
            }
        }
    }
}

/// Element writes on an array of three values. `cursor` walks from 0 to 4, so it leaves the index range on both sides.
@TLAModel(.fixture)
enum InPlaceArraySteps {
    @_FixtureState struct State {
        var row: [Int]
        var cursor: Int
        var partner: Int
        var stride: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case replace
        case replaceSum
        case copyNext
        case swap
        case swapSum
        case replaceOrSwap
        case advance
        case rewind
        case follow
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InPlaceArraySteps") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                row: .value([5, 3, 8]),
                cursor: .oneOf(IntRange(0, through: 2)),
                partner: .value(2),
                stride: .oneOf(SetExpr<Int>.literal(1, 9223372036854775807)))

            Do(Action.replace) {
                state.row[state.cursor].set(state.cursor * 10)
            }
            Do(Action.replaceSum) {
                state.row[state.cursor].set(state.cursor + state.stride)
            }
            Do(Action.copyNext) {
                state.row[state.cursor].set(state.row[state.cursor + 1])
            }
            Do(Action.swap) {
                state.row.swapAt(state.cursor, state.partner)
            }
            Do(Action.swapSum) {
                state.row.swapAt(state.partner, state.cursor + state.stride)
            }
            // A write under a condition assigns the whole new array. It is not an in-place step.
            Do(Action.replaceOrSwap) {
                If(state.partner < 2) {
                    state.row[state.cursor].set(state.partner + 20)
                } else: {
                    state.row.swapAt(state.cursor, state.partner)
                }
            }
            Do(Action.advance) {
                Guard(state.cursor < 4)
                Assign(state.cursor, to: state.cursor + 1)
            }
            Do(Action.rewind) {
                Guard(state.cursor > 0)
                Assign(state.cursor, to: state.cursor - 1)
            }
            Do(Action.follow) {
                Assign(state.partner, to: state.cursor)
            }
        }
    }
}

@TLAModel(.fixture)
enum InPlaceSequenceHistory {
    @_FixtureState struct State {
        var log: [Int]
        var row: [Int]
        var cursor: Int
        var divisor: Int
        var result: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case update
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InPlaceSequenceHistory") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                log: .value([5, 3, 8]),
                row: .value([5, 3, 8]),
                cursor: .oneOf(IntRange(0, through: 4)),
                divisor: .oneOf(IntRange(0, through: 1)),
                result: .value(0))

            Do(Action.update) {
                Assign(state.log, to: state.log.appending(state.result))
                state.row[state.cursor].set(state.result + 20)
                Assign(state.result, to: (state.result + 10) / state.divisor)
            }
        }
    }
}

/// Five collection writes before a division that always fails. Key 1 is in each collection and key 3 is in none.
@TLAModel(.fixture)
enum InPlaceWriteHistory {
    @_FixtureState struct State {
        var members: Set<Int>
        var updated: [Int: Int]
        var inserted: [Int: Int]
        var removed: [Int: Int]
        var row: [Int]
        var cursor: Int
        var partner: Int
        var result: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case update
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InPlaceWriteHistory") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                members: .value(Set<Int>([1, 5])),
                updated: .value([1: 10, 5: 50]),
                inserted: .value([1: 10, 5: 50]),
                removed: .value([1: 10, 5: 50]),
                row: .value([5, 3, 8]),
                cursor: .oneOf(SetExpr<Int>.literal(1, 3)),
                partner: .value(2),
                result: .value(0))

            Do(Action.update) {
                Assign(state.members, to: state.members.removing(state.cursor))
                Assign(state.updated, to: state.updated.updating(state.cursor, to: state.cursor + 20))
                state.inserted.updateValue(state.cursor + 30, forKey: state.cursor)
                state.removed.removeValue(forKey: state.cursor)
                state.row.swapAt(state.cursor, state.partner)
                Assign(state.result, to: 1 / state.result)
            }
        }
    }
}
