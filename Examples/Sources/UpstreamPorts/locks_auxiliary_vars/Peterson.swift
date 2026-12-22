// Two processes use flags and a turn variable to coordinate entry to a critical section.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/Peterson.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Peterson") @TLAModel(refinementTarget: true)
package struct PetersonModel {
    @TLAName("c") private(set) package var interested: TotalMap<Int, Bool> = TotalMap(keys: 1...2, repeating: false)
    private(set) package var turn = 1

    /// Upstream's `Other`: the process that is not `id`.
    static func other(_ id: Int) -> Int { 3 - id }

    // Upstream's Spec has no fairness, so every step may wait forever.
    @TLAName("proc") @Process
    private static func proc(@In(1...2) id: Int) async throws {
        while true {
            try await noncriticalSection(id)
            try await raiseInterestFlag(id)
            try await giveOtherProcessPriority(id)
            try await awaitPermissionToEnter(id)
            try await criticalSection(id)
            try await clearInterestFlag(id)
        }
    }

    @TLAName("a0") @Unfair @Step private func noncriticalSection(_ id: Int) {}

    @TLAName("a1") @Unfair @Step private mutating func raiseInterestFlag(_ id: Int) {
        interested[id] = true
    }

    @TLAName("a2") @Unfair @Step private mutating func giveOtherProcessPriority(_ id: Int) {
        turn = Self.other(id)
    }

    @TLAName("a3") @Unfair @Step private mutating func awaitPermissionToEnter(_ id: Int) throws {
        try #when(!interested[Self.other(id)] || turn == id)
    }

    @TLAName("cs") @Unfair @Step private func criticalSection(_ id: Int) {}

    @TLAName("a4") @Unfair @Step private mutating func clearInterestFlag(_ id: Int) {
        interested[id] = false
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(interested.keys) == Set(1...2) && (1...2).contains(turn)
    }

    var holders: Set<Int> {
        Set(1...2).filter { id in position[id] == .criticalSection || position[id] == .clearInterestFlag }
    }

    func flagShouldBeRaised(_ id: Int) -> Bool {
        position[id] == .giveOtherProcessPriority || position[id] == .awaitPermissionToEnter
            || position[id] == .criticalSection || position[id] == .clearInterestFlag
    }

    func hasGivenPriority(_ id: Int) -> Bool {
        position[id] == .awaitPermissionToEnter || position[id] == .criticalSection || position[id] == .clearInterestFlag
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        holders.count <= 1 && (1...2).allSatisfy { id in
            interested[id] == flagShouldBeRaised(id)
                && (!holders.contains(id) || turn == id || !hasGivenPriority(Self.other(id)))
        }
    }

    var lockPC: TotalMap<Int, String> {
        TotalMap(keys: 1...2) { id in
            position[id] == .noncriticalSection ? "l0"
                : (position[id] == .criticalSection ? "cs" : (position[id] == .clearInterestFlag ? "l2" : "l1"))
        }
    }

    @TLAName("LSpec") @Refinement var lockRefinement: LockModel {
        LockModel(lock: holders.isEmpty ? 1 : 0, position: SwiftTLA.formalProjection(lockPC))
    }
}
