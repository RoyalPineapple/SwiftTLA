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
@Fair
@TLAModel
package struct InitializationCertificate {
    package enum Location: String, CaseIterable, Sendable {
        case admit, cover, certify, compare, finish
        case done = "Done"
    }

    package let count: Int
    package let declared: Int
    package let entries: [Int]
    /// One entry for each plan entry and one more: the number of reads of earlier entries.
    package let offsets: [Int]
    package let reads: [Int]
    package let complete: [Bool]
    package let independent: [Bool]

    private(set) package var position: [Int]
    /// Entries admitted so far.
    private(set) package var admitted: Int = 0
    /// The entry whose tie-break is certified, or zero before that starts.
    private(set) package var cursor: Int = 0
    /// The variable compared with the entry at `cursor`.
    private(set) package var candidate: Int = 0
    private(set) package var reason: Int = 0
    private(set) package var offendingEntry: Int = 0
    private(set) package var offender: Int = 0
    private(set) package var pc: Location = .admit

    init(count: Int, declared: Int, entries: [Int], offsets: [Int], reads: [Int], complete: [Bool], independent: [Bool]) {
        self.count = count
        self.declared = declared
        self.entries = entries
        self.offsets = offsets
        self.reads = reads
        self.complete = complete
        self.independent = independent
        position = Array(repeating: 0, count: count)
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

    @Action("admit") mutating func admit() throws {
        try require(pc == .admit)
        if admitted == entries.count {
            pc = .cover
        } else if complete[admitted] {
            offendingEntry = admitted + 1
            reason = 1
            pc = .finish
        } else if position[entries[admitted] - 1] > 0
            || !(offsets[admitted]..<offsets[admitted + 1])
                .allSatisfy({ read in position[reads[read] - 1] > 0 }) {
            offendingEntry = admitted + 1
            reason = 2
            pc = .finish
        } else {
            admitted += 1
            position[entries[admitted - 1] - 1] = admitted
            pc = .admit
        }
    }

    @Action("cover") mutating func cover() throws {
        try require(pc == .cover)
        if entries.count == declared && (0..<declared).allSatisfy({ number in position[number] > 0 }) {
            cursor = 1
            pc = .certify
        } else {
            reason = 3
            pc = .finish
        }
    }

    @Action("certify") mutating func certify() throws {
        try require(pc == .certify)
        if cursor > entries.count {
            pc = .finish
        } else {
            candidate = 1
            pc = .compare
        }
    }

    @Action("compare") mutating func compare() throws {
        try require(pc == .compare)
        if candidate == entries[cursor - 1] {
            cursor += 1
            pc = .certify
        } else if position[candidate - 1] >= cursor
            && independent[position[candidate - 1] - 1]
            && (offsets[position[candidate - 1] - 1]..<offsets[position[candidate - 1]])
                .allSatisfy({ read in position[reads[read] - 1] < cursor }) {
            offendingEntry = cursor
            offender = candidate
            reason = 4
            pc = .finish
        } else {
            candidate += 1
            pc = .compare
        }
    }

    @Action("finish") mutating func finish() throws {
        try require(pc == .finish)
        pc = .done
    }

    // swiftlint:disable:next identifier_name
    @Action("Terminating") mutating func Terminating() throws {
        try require(pc == .done)
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        position.count == count
            && admitted >= 0 && admitted <= entries.count
            && cursor >= 0 && cursor <= entries.count + 1
            && candidate >= 0 && candidate <= declared
            && reason >= 0 && reason <= 4
            && offendingEntry >= 0 && offendingEntry <= entries.count
    }

    // A variable's position is the admitted entry that initialized it.
    @Invariant("positionsAreTheAdmittedEntries") var positionsAreTheAdmittedEntries: Bool {
        (0..<count).allSatisfy { number in
            position[number] >= 0 && position[number] <= admitted
                && (position[number] == 0 || entries[position[number] - 1] == (number + 1))
        }
        && (0..<admitted).allSatisfy { entry in
            position[entries[entry] - 1] == (entry + 1)
        }
    }

    // Each admitted entry needs no complete state and reads only variables of earlier entries.
    @Invariant("eachAdmittedEntryReadsOnlyEarlierEntries") var eachAdmittedEntryReadsOnlyEarlierEntries: Bool {
        (0..<admitted).allSatisfy { entry in
            !complete[entry]
                && (offsets[entry]..<offsets[(entry + 1)]).allSatisfy { read in
                    position[reads[read] - 1] >= 1 && position[reads[read] - 1] < (entry + 1)
                }
        }
    }

    // The tie-break starts only on a plan that initializes each declared variable once, and
    // no certified entry comes before a variable declared earlier that was ready.
    @Invariant("certifiedEntriesComeAfterEveryEarlierReadyVariable") var certifiedEntriesFollowEarlierReadyOnes: Bool {
        cursor == 0 || (
            admitted == entries.count && entries.count == declared
                && (0..<declared).allSatisfy { number in position[number] > 0 }
                && (1..<cursor).allSatisfy { entry in
                    (1..<entries[entry - 1]).allSatisfy { earlier in
                        position[earlier - 1] < entry || !independent[position[earlier - 1] - 1]
                            || !(offsets[position[earlier - 1] - 1]..<offsets[position[earlier - 1]])
                                .allSatisfy { read in position[reads[read] - 1] < entry }
                    }
                }
        )
    }

    // A finished run certified every entry, or names the first offender and what it broke.
    @Invariant("finishedRunCertifiesOrNamesTheFirstOffender") var finishedRunCertifiesOrNamesOffender: Bool {
        pc != .done
            || (reason == 0 && cursor == entries.count + 1)
            || (reason == 1 && offendingEntry == admitted + 1
                && complete[offendingEntry - 1])
            || (reason == 2 && offendingEntry == admitted + 1
                && !complete[offendingEntry - 1]
                && (position[entries[offendingEntry - 1] - 1] > 0
                    || (offsets[offendingEntry - 1]..<offsets[offendingEntry]).contains { read in
                        position[reads[read] - 1] == 0
                    }))
            || (reason == 3 && cursor == 0 && admitted == entries.count
                && (entries.count != declared
                    || (0..<declared).contains { number in position[number] == 0 }))
            || (reason == 4 && offendingEntry == cursor
                && offender >= 1 && offender < entries[cursor - 1]
                && position[offender - 1] >= cursor
                && independent[position[offender - 1] - 1]
                && (offsets[position[offender - 1] - 1]..<offsets[position[offender - 1]])
                    .allSatisfy { read in position[reads[read] - 1] < cursor }
                && (1..<offender).allSatisfy { earlier in
                    position[earlier - 1] < cursor || !independent[position[earlier - 1] - 1]
                        || !(offsets[position[earlier - 1] - 1]..<offsets[position[earlier - 1]])
                            .allSatisfy { read in position[reads[read] - 1] < cursor }
                })
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(pc == .done) }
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
