// Extra lock-acquisition steps expose intermediate states used to relate the lock to Peterson’s
// algorithm.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/LockHS.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("LockHS") @TLAModel
package struct LockHSModel {
    package enum Location: String, CaseIterable {
        case outside = "l0"
        case acquiring = "l1"
        case criticalSection = "cs"
        case releasing = "l2"
    }

    /// How many of the two stutter steps after `l1` the acquiring process still has to take.
    package enum StuttersLeft: Int, CaseIterable {
        case one = 1
        case two = 2
    }

    @TLATag("id")
    package enum Stutter: Hashable, Sendable {
        @TLAName("top") case idle
        @TLAName("l1") case acquire(ctxt: Int, val: StuttersLeft)
    }

    @TLAName("pc") private(set) package var locations: TotalMap<Int, Location> = TotalMap(keys: 1...2, repeating: Location.outside)
    private(set) package var lock = 1
    @TLAName("h_turn") private(set) package var turnHistory = 1
    @TLAName("s") private(set) package var acquisition: Stutter = .idle

    // l0, cs and l2 of either process, taken only while no acquisition is stuttering.
    @TLAName("NoStutter") @Action mutating func advanceOutsideAcquisition() throws {
        try #when(acquisition == .idle)
        let process = try #oneOf(1...2)
        switch locations[process] {
        case .outside:
            locations[process] = .acquiring
        case .acquiring:
            // l1 belongs to l1HS, which also starts the stutter.
            try #when(false)
        case .criticalSection:
            locations[process] = .releasing
        case .releasing:
            lock = 1
            locations[process] = .outside
        }
    }

    @TLAName("l1HS") @Action mutating func acquireLockOrAdvanceHistory(@In(1...2) process: Int) throws {
        switch acquisition {
        case .idle:
            try #when(locations[process] == .acquiring && lock == 1)
            lock = 0
            locations[process] = .criticalSection
            acquisition = .acquire(ctxt: process, val: .two)
        case .acquire(let owner, let left):
            try #when(owner == process)
            if left == .one {
                acquisition = .idle
            } else {
                // The first stutter mirrors Peterson's a2, which gives the turn away.
                turnHistory = 3 - process
                acquisition = .acquire(ctxt: process, val: .one)
            }
        }
    }

    var holders: Set<Int> { Set(1...2).filter { process in locations[process] == .criticalSection || locations[process] == .releasing } }

    @TLAName("LockInv") @Invariant var lockInvariant: Bool {
        holders.count <= 1 && (holders.isEmpty || lock == 0)
    }

    @TLAName("TypeOKHS") @Invariant var typeOK: Bool {
        (0...1).contains(lock) && (1...2).contains(turnHistory)
            && Set(locations.keys) == Set(1...2)
            && Self.hasValidOwner(acquisition)
    }

    /// Whether a stutter names one of the two processes. `StuttersLeft` already bounds `s.val`.
    static func hasValidOwner(_ history: Stutter) -> Bool {
        switch history {
        case .idle: true
        case .acquire(let owner, _): (1...2).contains(owner)
        }
    }

    /// Whether `process` holds the lock and still has stutter steps to take.
    static func isWaiting(_ history: Stutter, process: Int) -> Bool {
        if case .acquire(process, _) = history { true } else { false }
    }

    static func validHistory(_ history: Stutter, location: Location, turn: Int, process: Int) -> Bool {
        let waiting = Self.isWaiting(history, process: process)
        let mustYield = location == .releasing || (location == .criticalSection && history == .idle)
            || history == .acquire(ctxt: process, val: .one)
        return (!waiting || location == .criticalSection) && (!mustYield || turn == 3 - process)
    }

    @TLAName("InvHS") @Invariant var invariant: Bool {
        (1...2).allSatisfy { process in
            Self.validHistory(acquisition, location: locations[process], turn: turnHistory, process: process)
        }
    }

    /// The Lock step each location stands for.
    static func lockLabel(_ location: Location) -> String {
        switch location {
        case .outside: "l0"
        case .acquiring: "l1"
        case .criticalSection: "cs"
        case .releasing: "l2"
        }
    }

    var lockPC: TotalMap<Int, String> {
        locations.mapValues { Self.lockLabel($0) }
    }

    @TLAName("Spec") @Refinement var lockRefinement: LockModel {
        LockModel(lock: lock, position: SwiftTLA.formalProjection(lockPC))
    }

    /// Upstream's `pc_translation`: inside the critical section, the stuttering process is still at Peterson's a2
    /// or a3.
    static func petersonLabel(_ location: Location, history: Stutter, process: Int) -> String {
        switch location {
        case .outside: "a0"
        case .acquiring: "a1"
        case .releasing: "a4"
        case .criticalSection: Self.petersonInside(history, process: process)
        }
    }

    static func petersonInside(_ history: Stutter, process: Int) -> String {
        switch history {
        case .idle: "cs"
        case .acquire(let owner, let left): owner != process ? "cs" : (left == .two ? "a2" : "a3")
        }
    }

    var translatedPC: TotalMap<Int, String> {
        TotalMap(keys: 1...2) { process in
            Self.petersonLabel(locations[process], history: acquisition, process: process)
        }
    }

    var flags: TotalMap<Int, Bool> {
        locations.mapValues { $0 == .criticalSection || $0 == .releasing }
    }

    @TLAName("PSpec") @Refinement var petersonRefinement: PetersonModel {
        PetersonModel(interested: SwiftTLA.formalProjection(flags), turn: SwiftTLA.formalProjection(turnHistory),
            position: SwiftTLA.formalProjection(translatedPC))
    }
}
