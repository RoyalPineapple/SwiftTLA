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

    @TLATag("id")
    package enum Stutter: Hashable, Sendable {
        @TLAName("top") case idle
        @TLAName("l1") case acquire(ctxt: Int, val: Int)
    }

    @TLAName("pc") private(set) package var locations: TotalMap<Int, Location> = TotalMap(keys: 1...2, repeating: Location.outside)
    private(set) package var lock = 1
    @TLAName("h_turn") private(set) package var turnHistory = 1
    @TLAName("s") private(set) package var acquisition: Stutter = .idle

    var idle: Bool { Self.isIdle(acquisition) }

    @TLAName("NoStutter") @Action mutating func advanceOutsideAcquisition() throws {
        try #when(idle)
        let process = try #oneOf(1...2)
        let location = locations[process]
        try #when(location != .acquiring)
        if location == .outside {
            locations[process] = .acquiring
        } else if location == .criticalSection {
            locations[process] = .releasing
        } else {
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
            acquisition = .acquire(ctxt: process, val: 2)
        case .acquire(let owner, let remaining):
            try #when(owner == process)
            if remaining == 1 {
                acquisition = .idle
            } else {
                if remaining == 2 { turnHistory = 3 - process }
                acquisition = .acquire(ctxt: process, val: remaining - 1)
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
            && Self.wellTypedHistory(acquisition)
    }

    static func isIdle(_ history: Stutter) -> Bool {
        history == Stutter.idle
    }

    static func wellTypedHistory(_ history: Stutter) -> Bool {
        switch history {
        case .idle: true
        case .acquire(let owner, let remaining): (1...2).contains(owner) && (1...2).contains(remaining)
        }
    }

    /// Whether `process` holds the lock and still has stutter steps to take.
    static func isWaiting(_ history: Stutter, process: Int) -> Bool {
        if case .acquire(process, _) = history { true } else { false }
    }

    /// Whether `process` has one stutter step left.
    static func isLastStutter(_ history: Stutter, process: Int) -> Bool {
        if case .acquire(process, 1) = history { true } else { false }
    }

    static func validHistory(_ history: Stutter, location: Location, turn: Int, process: Int) -> Bool {
        let idle = Self.isIdle(history)
        let waiting = Self.isWaiting(history, process: process)
        let mustYield = location == .releasing || (location == .criticalSection && idle) || Self.isLastStutter(history, process: process)
        return (!waiting || location == .criticalSection) && (!mustYield || turn == 3 - process)
    }

    @TLAName("InvHS") @Invariant var invariant: Bool {
        (1...2).allSatisfy { process in
            Self.validHistory(acquisition, location: locations[process], turn: turnHistory, process: process)
        }
    }

    var lockPC: TotalMap<Int, String> {
        locations.mapValues { location in
            location == .outside ? "l0" : (location == .acquiring ? "l1" : (location == .criticalSection ? "cs" : "l2"))
        }
    }

    @TLAName("Spec") @Refinement var lockRefinement: LockModel {
        LockModel(lock: lock, position: SwiftTLA.formalProjection(lockPC))
    }

    static func petersonLocation(_ label: Location, history: Stutter, process: Int) -> String {
        label == .outside ? "a0" : (label == .acquiring ? "a1" : (label == .releasing ? "a4"
            : Self.petersonInside(history, process: process)))
    }

    static func petersonInside(_ history: Stutter, process: Int) -> String {
        switch history {
        case .idle: "cs"
        case .acquire(let owner, let remaining):
            owner != process ? "cs" : (remaining == 2 ? "a2" : (remaining == 1 ? "a3" : "error"))
        }
    }

    var translatedPC: TotalMap<Int, String> {
        TotalMap(keys: 1...2) { process in
            Self.petersonLocation(locations[process], history: acquisition, process: process)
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
