// Extra lock-acquisition steps expose intermediate states used to relate the lock to Peterson’s
// algorithm.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/LockHS.tla

import SwiftTLA
import SwiftTLAMacros

/// Lock acquisition takes two extra steps so observers can also see Peterson's intermediate states.
@TLAName("LockHS") @TLAModel
package struct LockHSModel {
    package enum HistoryTag: String, CaseIterable, Sendable {
        case idle = "top"
        case acquire = "l1"
    }

    package struct Idle: Hashable, Sendable { package let top: HistoryTag }
    package struct Pending: Hashable, Sendable {
        package let id: HistoryTag
        package let ctxt: Int
        package let val: Int
    }
    package typealias Stutter = OneOf<Idle, Pending>

    @TLAName("pc") private(set) package var locations: [Int: String] = [1: "l0", 2: "l0"]
    private(set) package var lock = 1
    @TLAName("h_turn") private(set) package var turnHistory = 1
    @TLAName("s") private(set) package var acquisition: Stutter = OneOf<Idle, Pending>.first(Idle(top: HistoryTag.idle))

    var idle: Bool { Self.isIdle(acquisition) }

    @TLAName("NoStutter") @Action mutating func advanceOutsideAcquisition() throws {
        try #when(idle)
        let process = try #oneOf(1...2)
        let location = locations[process]!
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
        if idle {
            try #when(locations[process]! == "l1" && lock == 1)
            lock = 0
            locations[process] = "cs"
            acquisition = OneOf<Idle, Pending>.second(Pending(id: HistoryTag.acquire, ctxt: process, val: 2))
        } else {
            let pending = acquisition.secondValue!
            try #when(pending.id == .acquire && pending.ctxt == process)
            if pending.val == 1 {
                acquisition = OneOf<Idle, Pending>.first(Idle(top: HistoryTag.idle))
            } else {
                if pending.val == 2 { turnHistory = 3 - process }
                acquisition = OneOf<Idle, Pending>.second(Pending(id: HistoryTag.acquire, ctxt: process, val: pending.val - 1))
            }
        }
    }

    var holders: Set<Int> { Set(1...2).filter { process in locations[process]! == "cs" || locations[process]! == "l2" } }

    @TLAName("LockInv") @Invariant var lockInvariant: Bool {
        holders.count <= 1 && (holders.isEmpty || lock == 0)
    }

    @TLAName("TypeOKHS") @Invariant var typeOK: Bool {
        (0...1).contains(lock) && (1...2).contains(turnHistory)
            && Set(locations.keys) == Set(1...2) && (1...2).allSatisfy { process in Set(["l0", "l1", "cs", "l2"]).contains(locations[process]!) }
            && (idle || (acquisition.secondValue!.id == .acquire
                && (1...2).contains(acquisition.secondValue!.ctxt) && (1...2).contains(acquisition.secondValue!.val)))
    }

    static func isIdle(_ history: Stutter) -> Bool {
        history == OneOf<Idle, Pending>.first(Idle(top: HistoryTag.idle))
    }

    static func validHistory(_ history: Stutter, location: String, turn: Int, process: Int) -> Bool {
        let idle = Self.isIdle(history)
        let waiting = !idle && history.secondValue!.ctxt == process
        let mustYield = location == "l2" || (location == "cs" && idle) || (waiting && history.secondValue!.val == 1)
        return (!waiting || location == "cs") && (!mustYield || turn == 3 - process)
    }

    @TLAName("InvHS") @Invariant var invariant: Bool {
        (1...2).allSatisfy { process in
            Self.validHistory(acquisition, location: locations[process]!, turn: turnHistory, process: process)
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
        Self.isIdle(history) || history.secondValue!.ctxt != process ? "cs"
            : (history.secondValue!.val == 2 ? "a2" : (history.secondValue!.val == 1 ? "a3" : "error"))
    }

    var translatedPC: [Int: String] {
        Dictionary(uniqueKeysWithValues: (1...2).map { process in
            (process, Self.petersonLocation(locations[process]!, history: acquisition, process: process))
        })
    }

    var flags: [Int: Bool] {
        Dictionary(uniqueKeysWithValues: (1...2).map { process in
            (process, Set(["a2", "a3", "cs", "a4"]).contains(translatedPC[process]!))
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
