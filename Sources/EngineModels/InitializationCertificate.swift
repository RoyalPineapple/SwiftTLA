import SwiftTLA
import SwiftTLAMacros

/// Check that an initialization plan is safe to run, complete and ordered consistently with the author's declarations.
///
/// ## Why there is a separate check
///
/// The lowerer constructs an initialization order using `DependencyOrder`. The IR also checks the actual plan it receives. Initializers must be safe while the state is still being built. Every declared variable must be initialized once. When several declarations have independently known read sets and an earlier declaration is ready, it must come first.
///
/// For example, an initializer that reads a starting value must run after the starting value is available. An initializer that asks whether an action is enabled needs a complete state and cannot run in that partially initialized state.
///
/// ## Input
///
/// The caller numbers the declared variables from 1 in declaration order. Any other variable named in the plan gets a number after them. Plan entry `e` has the ID of its variable in `entries[e - 1]`. Its read set occupies `offsets[e - 1]..<offsets[e]` in `reads`.
///
/// `complete[e - 1]` identifies initializers that need a complete state, such as a read of a checker register or an action-enabledness check. `independent[e - 1]` identifies initializers whose read sets are known exactly. The declaration-order tie-break can be certified only for those read sets. The tie-break skips candidates without that independent information.
///
/// ## Two passes and the result
///
/// The first pass reads the entries in plan order: `nextToAdmit` says whether one is left and `admit` admits it. `initializedBy[v - 1]` records the one-based entry that initialized variable `v`, with zero meaning uninitialized. `admit` checks dependencies and repeated initializations as it admits each entry, and the run stops at the first entry that fails. `cover` then checks coverage of the declared variables.
///
/// The second pass checks declaration order, one `certify` step for each entry, and stops at the first entry that fails. While certifying entry `cursor`, any variable whose recorded `initializedBy` entry is at or after `cursor` was still uninitialized before that entry. `wasReady` uses this fact to find whether an earlier declaration was ready at that point.
///
/// A finished run sets `reason` and, on failure, `offendingEntry`. The reasons are as follows.
///
/// - 0 means the plan is certified.
/// - 1 means an initializer needs a complete state.
/// - 2 means an entry reads a variable before it is initialized, or initializes one twice.
/// - 3 means the plan omits a declared variable or names an undeclared variable. `offendingEntry` is zero.
/// - 4 means an entry comes before an earlier declared variable that was already ready. `offender` names that variable.
///
/// The invariants check admitted entries, exact recorded initialization positions, certified declaration-order choices, and the first offending entry and reason of a failing run. `terminates` checks that the two passes finish: the process is weakly fair, and each pass reads each entry at most once.
///
/// It replaces the hand-written certification in `IRProgram.validateInitializationDependencies`.
/// That certification is the independent check on the initialization order the `DependencyOrder`
/// machine gives the lowerer, so this model shares nothing with that one. Each line of the hand-written
/// code maps to a step:
///
///     for entry in behavior.initializations {               -> `nextToAdmit`, then `admit`, one entry a step
///         guard !effect.requiresCompleteState               -> `admit`, reason 1
///         guard unavailable.isEmpty, !initialized.contains  -> `admit`, reason 2
///         initialized.insert(entry.variable)                -> `admit` sets `initializedBy`
///     guard initialized == Set(layout.variables.map(\.id))  -> `cover`, reason 3
///     for entry in behavior.initializations {               -> `certify`, one entry a step
///         layout.variables.prefix { $0.id != entry.variable }.first {
///             remaining.contains, hasIndependentReadSet,
///             variables.isDisjoint(with: remaining) }       -> `certify`: `firstReady`, reason 4
///         remaining.remove(entry.variable)                  -> `certify` moves `cursor` on
@TLAModel
package struct InitializationCertificate {
    package let count: Int
    package let declared: Int
    package let entries: [Int]
    /// One entry for each plan entry and one more: the number of reads of earlier entries.
    package let offsets: [Int]
    package let reads: [Int]
    package let complete: [Bool]
    package let independent: [Bool]

    private(set) package var initializedBy: [Int]
    /// Entries admitted so far.
    private(set) package var admitted: Int = 0
    /// The entry whose tie-break is certified next, or zero before that starts.
    private(set) package var cursor: Int = 0
    private(set) package var reason: Int = 0
    private(set) package var offendingEntry: Int = 0
    private(set) package var offender: Int = 0

    init(count: Int, declared: Int, entries: [Int], offsets: [Int], reads: [Int], complete: [Bool], independent: [Bool]) {
        self.count = count
        self.declared = declared
        self.entries = entries
        self.offsets = offsets
        self.reads = reads
        self.complete = complete
        self.independent = independent
        initializedBy = Array(repeating: 0, count: count)
    }

    static func orderedRun(_ reads: [Int], from lower: Int, to upper: Int) -> Bool {
        lower == upper || (lower < upper && (lower + 1..<upper).allSatisfy { read in
            reads[read - 1] < reads[read]
        })
    }

    var orderedEntries: Bool {
        (0..<entries.count).allSatisfy { entry in
            entries[entry] >= 1 && entries[entry] <= count
                && Self.orderedRun(reads, from: offsets[entry], to: offsets[entry + 1])
        }
    }

    // One increasing run of reads for each entry, and every number in the plan is a variable.
    @Assumption var validConfiguration: Bool {
        count >= 0 && declared >= 0 && declared <= count
            && offsets.count == entries.count + 1
            && complete.count == entries.count
            && independent.count == entries.count
            && offsets[0] == 0 && offsets[entries.count] == reads.count
            && orderedEntries
            && (0..<reads.count).allSatisfy { read in
                reads[read] >= 1 && reads[read] <= count
            }
    }

    /// Whether declared variable `earlier` was ready before entry `entry` with an independent read set: it is
    /// initialized at or after `entry`, by an entry whose reads were all initialized before `entry`.
    func wasReady(_ earlier: Int, before entry: Int) -> Bool {
        initializedBy[earlier - 1] >= entry
            && independent[initializedBy[earlier - 1] - 1]
            && (offsets[initializedBy[earlier - 1] - 1]..<offsets[initializedBy[earlier - 1]])
                .allSatisfy { read in initializedBy[reads[read] - 1] < entry }
    }

    /// The first variable from `variable` on, before `end`, that was ready before entry `entry`, or `end`.
    func firstReady(from variable: Int, before end: Int, entry: Int) -> Int {
        variable == end || wasReady(variable, before: entry) ? variable
            : firstReady(from: variable + 1, before: end, entry: entry)
    }

    /// Admits the entries in plan order and checks coverage, then certifies each entry against the earlier
    /// declarations. Stops at the first entry or check that fails.
    @Process private static func run() async throws {
        while try await nextToAdmit() {
            guard try await admit() else { return }
        }
        guard try await cover() else { return }
        while try await certify() {}
    }

    /// Whether an entry is left to admit.
    @Step private mutating func nextToAdmit() -> Bool {
        admitted < entries.count
    }

    /// Admits the next entry. False when it fails: it needs a complete state, reads a variable not yet
    /// initialized, or initializes one again.
    @Step private mutating func admit() -> Bool {
        if complete[admitted] {
            offendingEntry = admitted + 1
            reason = 1
            return false
        }
        if initializedBy[entries[admitted] - 1] > 0
            || !(offsets[admitted]..<offsets[admitted + 1])
                .allSatisfy({ read in initializedBy[reads[read] - 1] > 0 }) {
            offendingEntry = admitted + 1
            reason = 2
            return false
        }
        admitted += 1
        initializedBy[entries[admitted - 1] - 1] = admitted
        return true
    }

    /// Says whether the plan initializes every declared variable once.
    @Step private mutating func cover() -> Bool {
        if entries.count == declared && (0..<declared).allSatisfy({ number in initializedBy[number] > 0 }) {
            cursor = 1
            return true
        }
        reason = 3
        return false
    }

    /// Certifies the entry at `cursor`: no variable declared before its own was ready before it. False after the
    /// last entry, and at an entry that comes after such a variable, the offender.
    @Step private mutating func certify() -> Bool {
        if cursor > entries.count {
            return false
        }
        let ready = firstReady(from: 1, before: entries[cursor - 1], entry: cursor)
        if ready < entries[cursor - 1] {
            offendingEntry = cursor
            offender = ready
            reason = 4
            return false
        }
        cursor += 1
        return true
    }

    @Invariant var cursorsStayInRange: Bool {
        initializedBy.count == count
            && admitted >= 0 && admitted <= entries.count
            && cursor >= 0 && cursor <= entries.count + 1
            && reason >= 0 && reason <= 4
            && offendingEntry >= 0 && offendingEntry <= entries.count
    }

    // `initializedBy` records exactly the admitted entries: each admitted entry is recorded against the variable
    // it initializes, and every recorded entry is an admitted one that initializes that variable.
    @Invariant var initializedByRecordsTheAdmittedEntries: Bool {
        (0..<count).allSatisfy { number in
            initializedBy[number] >= 0 && initializedBy[number] <= admitted
                && (initializedBy[number] == 0 || entries[initializedBy[number] - 1] == (number + 1))
        }
        && (0..<admitted).allSatisfy { entry in
            initializedBy[entries[entry] - 1] == (entry + 1)
        }
    }

    // Each admitted entry needs no complete state and reads only variables of earlier entries.
    @Invariant var eachAdmittedEntryReadsOnlyEarlierEntries: Bool {
        (0..<admitted).allSatisfy { entry in
            !complete[entry]
                && (offsets[entry]..<offsets[(entry + 1)]).allSatisfy { read in
                    initializedBy[reads[read] - 1] >= 1 && initializedBy[reads[read] - 1] < (entry + 1)
                }
        }
    }

    // The tie-break starts only on a plan that initializes each declared variable once, and
    // no certified entry comes before a variable declared earlier that was ready.
    @TLAName("certifiedEntriesComeAfterEveryEarlierReadyVariable") @Invariant var certifiedEntriesFollowEarlierReadyOnes: Bool {
        cursor == 0 || (
            admitted == entries.count && entries.count == declared
                && (0..<declared).allSatisfy { number in initializedBy[number] > 0 }
                && (1..<cursor).allSatisfy { entry in
                    (1..<entries[entry - 1]).allSatisfy { earlier in
                        let producer: Int = initializedBy[earlier - 1]
                        return producer < entry || !independent[producer - 1]
                            || !(offsets[producer - 1]..<offsets[producer])
                                .allSatisfy { read in initializedBy[reads[read] - 1] < entry }
                    }
                }
        )
    }

    // A finished run certified every entry, or names the first offender and what it broke.
    @TLAName("finishedRunCertifiesOrNamesTheFirstOffender") @Invariant var finishedRunCertifiesOrNamesOffender: Bool {
        position != .finished
            || (reason == 0 && cursor == entries.count + 1)
            || (reason == 1 && offendingEntry == admitted + 1
                && complete[offendingEntry - 1])
            || (reason == 2 && offendingEntry == admitted + 1
                && !complete[offendingEntry - 1]
                && (initializedBy[entries[offendingEntry - 1] - 1] > 0
                    || (offsets[offendingEntry - 1]..<offsets[offendingEntry]).contains { read in
                        initializedBy[reads[read] - 1] == 0
                    }))
            || (reason == 3 && cursor == 0 && admitted == entries.count
                && (entries.count != declared
                    || (0..<declared).contains { number in initializedBy[number] == 0 }))
            || (reason == 4 && offendingEntry == cursor
                && offender >= 1 && offender < entries[cursor - 1]
                && initializedBy[offender - 1] >= cursor
                && independent[initializedBy[offender - 1] - 1]
                && (offsets[initializedBy[offender - 1] - 1]..<offsets[initializedBy[offender - 1]])
                    .allSatisfy { read in initializedBy[reads[read] - 1] < cursor }
                && (1..<offender).allSatisfy { earlier in
                    initializedBy[earlier - 1] < cursor || !independent[initializedBy[earlier - 1] - 1]
                        || !(offsets[initializedBy[earlier - 1] - 1]..<offsets[initializedBy[earlier - 1]])
                            .allSatisfy { read in initializedBy[reads[read] - 1] < cursor }
                })
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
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

    /// A step limit no run reaches. Admitting takes a `nextToAdmit` and an `admit` for each entry and one more
    /// `nextToAdmit`, covering one step, and the tie-break a `certify` for each entry and one more.
    package var stepBound: Int { 3 * entries.count + 4 }
}
