import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// One-key dictionary changes. `cursor` walks up and down so a long walk meets every key present and absent.
@TLAModel(.fixture)
enum DictionaryKeySteps {
    @_FixtureState struct State {
        var table: [Int: Int]
        var flags: [Bool: Int]
        var cursor: Int
        var stride: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case put
        case overwrite
        case drop
        case dropPresent
        case putSum
        case dropSum
        case flag
        case unflag
        case move
        case shift
        case pair
        case putBoth
        case rewind
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DictionaryKeySteps") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                table: .value([1: 100]),
                flags: .value([:]),
                cursor: .oneOf(IntRange(0, through: 2)),
                stride: .oneOf(SetExpr<Int>.literal(1, 9223372036854775807)))

            Do(Action.put) {
                Guard(state.cursor < 5)
                state.table.updateValue(state.cursor + 10, forKey: state.cursor)
                state.cursor.set(state.cursor + 1)
            }
            // The key is present after `put` and absent otherwise; the value differs from the one `put` wrote.
            Do(Action.overwrite) {
                state.table.updateValue(state.cursor + 20, forKey: state.cursor)
            }
            Do(Action.drop) {
                state.table.removeValue(forKey: state.cursor)
            }
            Do(Action.dropPresent) {
                Guard(state.table.keys.contains(state.cursor))
                Assign(state.table, to: state.table.removingValue(forKey: state.cursor))
            }
            // The value can overflow whether or not the key is present.
            Do(Action.putSum) {
                Assign(state.table, to: state.table.updatingValue(state.cursor + state.stride, forKey: state.cursor))
            }
            // The key can overflow.
            Do(Action.dropSum) {
                state.table.removeValue(forKey: state.cursor + state.stride)
            }
            Do(Action.flag) {
                state.flags.updateValue(state.cursor, forKey: state.cursor > 1)
            }
            Do(Action.unflag) {
                state.flags.removeValue(forKey: state.cursor > 1)
            }
            // Two dictionaries change in one step: a key moves from one to the other.
            Do(Action.move) {
                Guard(state.table.keys.contains(state.cursor))
                state.flags.updateValue(state.table[state.cursor], forKey: state.cursor > 1)
                state.table.removeValue(forKey: state.cursor)
            }
            // A removal and an insertion in one expression: the value moves to the next key.
            Do(Action.shift) {
                Guard(state.table.keys.contains(state.cursor))
                state.table.set(state.table.removingValue(forKey: state.cursor)
                    .updatingValue(state.table[state.cursor], forKey: state.cursor + 1))
            }
            Do(Action.pair) {
                state.table.set(state.table.updatingValue(0, forKey: state.cursor).updatingValue(1, forKey: state.cursor + 1))
            }
            // The key and the value both overflow at the largest stride; the key's sum is evaluated first.
            Do(Action.putBoth) {
                state.table.updateValue(state.stride + state.cursor, forKey: state.cursor + state.stride)
            }
            Do(Action.rewind) {
                Guard(state.cursor > 0)
                state.cursor.set(state.cursor - 1)
            }
        }
    }
}

/// A dictionary that grows and shrinks one key at a time. `count` is the number of keys.
///
/// Each of the three keys is absent, or maps to 0 or 1: 27 reachable states.
@TLAModel(.fixture)
enum GrowingDictionary {
    @_FixtureState struct State {
        var entries: [Int: Int]
        var count: Int
    }

    enum Action: Hashable, Sendable {
        case add(key: Int)
        case replace(key: Int, value: Int)
        case drop(key: Int)
        case dropAbsent(key: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GrowingDictionary") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                entries: .value([:]),
                count: .value(0))

            Do(Action.Label.add, over: IntRange(0, through: 2)) { key in
                Guard(!state.entries.keys.contains(key))
                state.entries.updateValue(0, forKey: key)
                state.count.set(state.count + 1)
            }
            Do(Action.Label.replace, over: IntRange(0, through: 2), IntRange(0, through: 1)) { key, value in
                Guard(state.entries.keys.contains(key))
                state.entries.updateValue(value, forKey: key)
            }
            Do(Action.Label.drop, over: IntRange(0, through: 2)) { key in
                Guard(state.entries.keys.contains(key))
                state.entries.removeValue(forKey: key)
                state.count.set(state.count - 1)
            }
            Do(Action.Label.dropAbsent, over: IntRange(0, through: 2)) { key in
                Guard(!state.entries.keys.contains(key))
                state.entries.removeValue(forKey: key)
            }
            Invariant("CountsKeys") { state.entries.keys.count == state.count }
            Invariant("ValuesAreBits") { state.entries.keys.allSatisfy { key in state.entries[key] <= 1 } }
        }
    }
}

/// Counts how often each value occurs in the configured input, then forgets the values that occurred once.
@TLAModel(.fixture)
enum SequentialTally {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Sequences(of: IntRange(0, through: 2))) package let input: [Int]
    }

    @_FixtureState struct State {
        var pending: [Int]
        var tally: [Int: Int]
        var cursor: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case count
        case prune
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SequentialTally") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                pending: .value(config.input),
                tally: .value([:]))

            Algorithm("tally", label: "SequentialTally") {
                While(Action.count, state.pending.count > 0) {
                    If(state.tally.keys.contains(state.pending.head())) {
                        state.tally.updateValue(state.tally[state.pending.head()] + 1, forKey: state.pending.head())
                    } else: {
                        state.tally.updateValue(1, forKey: state.pending.head())
                    }
                    state.pending.set(state.pending.tail())
                }
                While(Action.prune, state.cursor <= 2) {
                    If(state.tally.keys.contains(state.cursor) && state.tally[state.cursor] == 1) {
                        state.tally.removeValue(forKey: state.cursor)
                    }
                    state.cursor.set(state.cursor + 1)
                }
            }
        }
    }
}
