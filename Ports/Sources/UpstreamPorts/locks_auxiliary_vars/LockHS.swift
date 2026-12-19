// Extra lock-acquisition steps expose intermediate states used to relate the lock to Peterson’s
// algorithm.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/LockHS.tla

import SwiftTLA
import SwiftTLAMacros

/// Lock acquisition takes two extra steps so observers can also see Peterson's intermediate states.
@TLAName("LockHS") @TLAModel
package struct LockHSModel {
    /// The stuttering history: idle, or an acquisition by process `ctxt` with `val` stutter steps left.
    @TLATag("id")
    package enum Stutter: Hashable, Sendable {
        @TLAName("top") case idle
        @TLAName("l1") case acquire(ctxt: Int, val: Int)
    }

    @TLAName("pc") private(set) package var locations: TotalMap<Int, String> = TotalMap(keys: 1...2, repeating: "l0")
    private(set) package var lock = 1
    @TLAName("h_turn") private(set) package var turnHistory = 1
    @TLAName("s") private(set) package var acquisition: Stutter = .idle

    var idle: Bool { Self.isIdle(acquisition) }

    @TLAName("NoStutter") @Action mutating func advanceOutsideAcquisition() throws {
        try #when(idle)
        let process = try #oneOf(1...2)
        let location = locations[process]
        try #when(location == "l0" || location == "cs" || location == "l2")
        if location == "l0" {
            locations[process] = "l1"
        } else if location == "cs" {
            locations[process] = "l2"
        } else {
            lock = 1
            locations[process] = "l0"
        }
    }

    @TLAName("l1HS") @Action mutating func acquireLockOrAdvanceHistory(@In(1...2) process: Int) throws {
        switch acquisition {
        case .idle:
            try #when(locations[process] == "l1" && lock == 1)
            lock = 0
            locations[process] = "cs"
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

    var holders: Set<Int> { Set(1...2).filter { process in locations[process] == "cs" || locations[process] == "l2" } }

    @TLAName("LockInv") @Invariant var lockInvariant: Bool {
        holders.count <= 1 && (holders.isEmpty || lock == 0)
    }

    @TLAName("TypeOKHS") @Invariant var typeOK: Bool {
        (0...1).contains(lock) && (1...2).contains(turnHistory)
            && Set(locations.keys) == Set(1...2) && (1...2).allSatisfy { process in Set(["l0", "l1", "cs", "l2"]).contains(locations[process]) }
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

    static func validHistory(_ history: Stutter, location: String, turn: Int, process: Int) -> Bool {
        let idle = Self.isIdle(history)
        let waiting = Self.isWaiting(history, process: process)
        let mustYield = location == "l2" || (location == "cs" && idle) || Self.isLastStutter(history, process: process)
        return (!waiting || location == "cs") && (!mustYield || turn == 3 - process)
    }

    @TLAName("InvHS") @Invariant var invariant: Bool {
        (1...2).allSatisfy { process in
            Self.validHistory(acquisition, location: locations[process], turn: turnHistory, process: process)
        }
    }

    @TLAName("Spec") @Refinement var lockRefinement: LockModel.Machine.RefinementState {
        .init(lock: lock, pc: locations)
    }

    static func petersonLocation(_ label: String, history: Stutter, process: Int) -> String {
        label == "l0" ? "a0" : (label == "l1" ? "a1" : (label == "l2" ? "a4"
            : (label == "cs" ? Self.petersonInside(history, process: process) : "error")))
    }

    static func petersonInside(_ history: Stutter, process: Int) -> String {
        switch history {
        case .idle: "cs"
        case .acquire(let owner, let remaining):
            owner != process ? "cs" : (remaining == 2 ? "a2" : (remaining == 1 ? "a3" : "error"))
        }
    }

    var translatedPC: [Int: String] {
        Dictionary(uniqueKeysWithValues: (1...2).map { process in
            (process, Self.petersonLocation(locations[process], history: acquisition, process: process))
        })
    }

    var flags: [Int: Bool] {
        Dictionary(uniqueKeysWithValues: (1...2).map { process in
            (process, Set(["a2", "a3", "cs", "a4"])
                .contains(Self.petersonLocation(locations[process], history: acquisition, process: process)))
        })
    }

    @TLAName("PSpec") @Refinement var petersonRefinement: PetersonModel.Machine.RefinementState {
        .init(interested: SwiftTLA.formalProjection(flags), turn: SwiftTLA.formalProjection(turnHistory), pc: translatedPC)
    }
}

package enum LockHSChecks {
    package typealias Run = LockHSModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        label: "LockHS",
        checking: [.LockInv, .TypeOKHS, .InvHS, .Spec, .PSpec])

    package static let scenarios = [published]
}
