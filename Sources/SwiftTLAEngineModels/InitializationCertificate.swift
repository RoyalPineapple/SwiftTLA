import SwiftTLA
import SwiftTLAMacros

/// The certificate of an initialization plan: each initializer reads only variables initialized before
/// it, the plan initializes every declared variable once, and no initializer comes before a variable
/// that was ready earlier in declaration order. Otherwise the first offender and what it broke.
///
/// Variables are numbered from one: the declared variables first, in declaration order, then any other
/// variable the plan names. Entry `e` of the plan initializes `entries[e]`; it reads the variables at
/// positions `offsets[e] + 1` through `offsets[e + 1]` of `reads`, in increasing order. `complete[e]`
/// says the initializer needs a complete state (it tests action enabledness or reads a checker
/// register). `independent[e]` says its read set is exactly the variables it may read, so the tie-break
/// can be certified for it; the others are skipped by the tie-break.
///
/// `position[v]` is the entry that initialized `v`, or zero. While the plan is being admitted, a
/// variable is initialized when its position is not zero. While the tie-break is certified at entry
/// `cursor`, a variable is not yet initialized when its position is `cursor` or later.
///
/// `reason` is zero for a certified plan; otherwise `offendingEntry` broke it:
///   1  the initializer needs a complete state;
///   2  it reads a variable not initialized before it, or initializes one a second time;
///   3  the plan omits a declared variable or names one that is not declared (`offendingEntry` is zero);
///   4  it comes before `offender`, a variable declared earlier that was ready.
///
/// It replaces the hand-written certification in `IRProgram.validateInitializationDependencies`.
/// That certification is the independent check on the initialization order the `DependencyOrder`
/// machine gives the lowerer, so this model shares nothing with that one. Each line of the hand-written
/// code maps to a step:
///
///     for entry in behavior.initializations {               -> `admit`, one entry a step
///         guard !effect.requiresCompleteState               -> `admit`, reason 1
///         guard unavailable.isEmpty, !initialized.contains  -> `admit`, reason 2
///         initialized.insert(entry.variable)                -> `admit` sets `position`
///     guard initialized == Set(layout.variables.map(\.id))  -> `cover`, reason 3
///     for entry in behavior.initializations {               -> `certify`, one entry a step
///         layout.variables.prefix { $0.id != entry.variable }.first {
///             remaining.contains, hasIndependentReadSet,
///             variables.isDisjoint(with: remaining) }       -> `compare`, one candidate a step, reason 4
///         remaining.remove(entry.variable)                  -> `compare` moves `cursor` on
@TLAModel
package enum InitializationCertificate {
    package struct Configuration: Sendable {
        package let count: Int
        package let declared: Int
        package let entries: [Int]
        /// One entry for each plan entry and one more: the number of reads of earlier entries.
        package let offsets: [Int]
        package let reads: [Int]
        package let complete: [Bool]
        package let independent: [Bool]
    }

    package struct State {
        package var position: [Int]
        /// Entries admitted so far.
        package var admitted: Int = 0
        /// The entry whose tie-break is certified, or zero before that starts.
        package var cursor: Int = 0
        /// The variable compared with the entry at `cursor`.
        package var candidate: Int = 0
        package var reason: Int = 0
        package var offendingEntry: Int = 0
        package var offender: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case admit
        case cover
        case certify
        case compare
        case finish
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "InitializationCertificate") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                position: .value(SequenceMapping(length: config.count) { _ in 0 }))

            // One increasing run of reads for each entry, and every number in the plan is a variable.
            Assume(
                config.count >= 0 && config.declared >= 0 && config.declared <= config.count
                    && config.offsets.count == config.entries.count + 1
                    && config.complete.count == config.entries.count
                    && config.independent.count == config.entries.count
                    && config.offsets[1] == 0 && config.offsets[config.entries.count + 1] == config.reads.count
                    && IntRange(1, through: config.entries.count).allSatisfy { entry in
                        config.entries[entry] >= 1 && config.entries[entry] <= config.count
                            && config.offsets[entry] <= config.offsets[entry + 1]
                            && IntRange(config.offsets[entry] + 1, through: config.offsets[entry + 1] - 1)
                                .allSatisfy { read in config.reads[read] < config.reads[read + 1] }
                    }
                    && IntRange(1, through: config.reads.count).allSatisfy { read in
                        config.reads[read] >= 1 && config.reads[read] <= config.count
                    }
            )

            Algorithm("InitializationCertificate", fairness: .weak) {
                Do(Action.admit) {
                    If(state.admitted == config.entries.count) {
                        Goto(Action.cover)
                    }.ElseIf(config.complete[state.admitted + 1]) {
                        state.offendingEntry.set(state.admitted + 1)
                        state.reason.set(1)
                        Goto(Action.finish)
                    }.ElseIf(state.position[config.entries[state.admitted + 1]] > 0
                        || !IntRange(config.offsets[state.admitted + 1] + 1, through: config.offsets[state.admitted + 2])
                            .allSatisfy { read in state.position[config.reads[read]] > 0 }) {
                        state.offendingEntry.set(state.admitted + 1)
                        state.reason.set(2)
                        Goto(Action.finish)
                    } else: {
                        state.admitted += 1
                        state.position[config.entries[state.admitted]].set(state.admitted)
                        Goto(Action.admit)
                    }
                }
                Do(Action.cover) {
                    If(config.entries.count == config.declared
                        && IntRange(1, through: config.declared).allSatisfy { number in state.position[number] > 0 }) {
                        state.cursor.set(1)
                        Goto(Action.certify)
                    } else: {
                        state.reason.set(3)
                        Goto(Action.finish)
                    }
                }
                Do(Action.certify) {
                    If(state.cursor > config.entries.count) {
                        Goto(Action.finish)
                    } else: {
                        state.candidate.set(1)
                        Goto(Action.compare)
                    }
                }
                Do(Action.compare) {
                    If(state.candidate == config.entries[state.cursor]) {
                        state.cursor += 1
                        Goto(Action.certify)
                    }.ElseIf(state.position[state.candidate] >= state.cursor
                        && config.independent[state.position[state.candidate]]
                        && IntRange(config.offsets[state.position[state.candidate]] + 1,
                                    through: config.offsets[state.position[state.candidate] + 1])
                            .allSatisfy { read in state.position[config.reads[read]] < state.cursor }) {
                        state.offendingEntry.set(state.cursor)
                        state.offender.set(state.candidate)
                        state.reason.set(4)
                        Goto(Action.finish)
                    } else: {
                        state.candidate += 1
                        Goto(Action.compare)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }

                Invariant("cursorsStayInRange") {
                    state.position.count == config.count
                        && state.admitted >= 0 && state.admitted <= config.entries.count
                        && state.cursor >= 0 && state.cursor <= config.entries.count + 1
                        && state.candidate >= 0 && state.candidate <= config.declared
                        && state.reason >= 0 && state.reason <= 4
                        && state.offendingEntry >= 0 && state.offendingEntry <= config.entries.count
                }
                // A variable's position is the admitted entry that initialized it.
                Invariant("positionsAreTheAdmittedEntries") {
                    IntRange(1, through: config.count).allSatisfy { number in
                        state.position[number] >= 0 && state.position[number] <= state.admitted
                            && (state.position[number] == 0 || config.entries[state.position[number]] == number)
                    }
                    && IntRange(1, through: state.admitted).allSatisfy { entry in
                        state.position[config.entries[entry]] == entry
                    }
                }
                // Each admitted entry needs no complete state and reads only variables of earlier entries.
                Invariant("eachAdmittedEntryReadsOnlyEarlierEntries") {
                    IntRange(1, through: state.admitted).allSatisfy { entry in
                        !config.complete[entry]
                            && IntRange(config.offsets[entry] + 1, through: config.offsets[entry + 1]).allSatisfy { read in
                                state.position[config.reads[read]] >= 1 && state.position[config.reads[read]] < entry
                            }
                    }
                }
                // The tie-break starts only on a plan that initializes each declared variable once, and
                // no certified entry comes before a variable declared earlier that was ready.
                Invariant("certifiedEntriesComeAfterEveryEarlierReadyVariable") {
                    state.cursor == 0 || (
                        state.admitted == config.entries.count && config.entries.count == config.declared
                            && IntRange(1, through: config.declared).allSatisfy { number in state.position[number] > 0 }
                            && IntRange(1, through: state.cursor - 1).allSatisfy { entry in
                                IntRange(1, through: config.entries[entry] - 1).allSatisfy { earlier in
                                    state.position[earlier] < entry || !config.independent[state.position[earlier]]
                                        || !IntRange(config.offsets[state.position[earlier]] + 1,
                                                     through: config.offsets[state.position[earlier] + 1])
                                            .allSatisfy { read in state.position[config.reads[read]] < entry }
                                }
                            }
                    )
                }
                // A finished run certified every entry, or names the first offender and what it broke.
                Invariant("finishedRunCertifiesOrNamesTheFirstOffender") {
                    !Finished()
                        || (state.reason == 0 && state.cursor == config.entries.count + 1)
                        || (state.reason == 1 && state.offendingEntry == state.admitted + 1
                            && config.complete[state.offendingEntry])
                        || (state.reason == 2 && state.offendingEntry == state.admitted + 1
                            && !config.complete[state.offendingEntry]
                            && (state.position[config.entries[state.offendingEntry]] > 0
                                || IntRange(config.offsets[state.offendingEntry] + 1,
                                            through: config.offsets[state.offendingEntry + 1]).contains { read in
                                    state.position[config.reads[read]] == 0
                                }))
                        || (state.reason == 3 && state.cursor == 0 && state.admitted == config.entries.count
                            && (config.entries.count != config.declared
                                || IntRange(1, through: config.declared).contains { number in state.position[number] == 0 }))
                        || (state.reason == 4 && state.offendingEntry == state.cursor
                            && state.offender >= 1 && state.offender < config.entries[state.cursor]
                            && state.position[state.offender] >= state.cursor
                            && config.independent[state.position[state.offender]]
                            && IntRange(config.offsets[state.position[state.offender]] + 1,
                                        through: config.offsets[state.position[state.offender] + 1])
                                .allSatisfy { read in state.position[config.reads[read]] < state.cursor }
                            && IntRange(1, through: state.offender - 1).allSatisfy { earlier in
                                state.position[earlier] < state.cursor || !config.independent[state.position[earlier]]
                                    || !IntRange(config.offsets[state.position[earlier]] + 1,
                                                 through: config.offsets[state.position[earlier] + 1])
                                        .allSatisfy { read in state.position[config.reads[read]] < state.cursor }
                            })
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension InitializationCertificate.Configuration {
    /// A plan over `count` numbered variables, the first `declared` of them declared: each entry names
    /// the variable it initializes, what it reads in increasing order, and its two flags.
    package init(count: Int, declared: Int,
         entries: [(variable: Int, reads: [Int], complete: Bool, independent: Bool)]) {
        self.init(count: count, declared: declared, entries: entries.map(\.variable),
                  offsets: entries.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.reads.count) },
                  reads: entries.flatMap(\.reads), complete: entries.map(\.complete),
                  independent: entries.map(\.independent))
    }

    /// A step limit no run reaches. Admitting takes a step for each entry and one more, covering one,
    /// and the tie-break a `certify` for each entry and one more, and a `compare` for each declared
    /// variable before the entry's own and one for the entry's own.
    package var stepBound: Int { (entries.count + 2) * (declared + 3) + 8 }
}
