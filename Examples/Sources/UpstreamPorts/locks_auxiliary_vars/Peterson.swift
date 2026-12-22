// Two processes use flags and a turn variable to coordinate entry to a critical section.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/Peterson.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Peterson") @TLAModel(refinementTarget: true)
package struct PetersonModel {
    package enum Process: Int, CaseIterable {
        case one = 1
        case two = 2
    }

    @TLAName("c") private(set) package var interested: TotalMap<Process, Bool> = TotalMap(repeating: false)
    private(set) package var turn: Process = .one

    static func process(_ id: Int) -> Process { id == 1 ? Process.one : Process.two }

    static func number(_ process: Process) -> Int { process == .one ? 1 : 2 }

    static func otherProcess(_ process: Process) -> Process { process == .one ? Process.two : Process.one }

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
        interested[Self.process(id)] = true
    }

    @TLAName("a2") @Unfair @Step private mutating func giveOtherProcessPriority(_ id: Int) {
        turn = Self.otherProcess(Self.process(id))
    }

    @TLAName("a3") @Unfair @Step private mutating func awaitPermissionToEnter(_ id: Int) throws {
        let process = Self.process(id)
        try #when(!interested[Self.otherProcess(process)] || turn == process)
    }

    @TLAName("cs") @Unfair @Step private func criticalSection(_ id: Int) {}

    @TLAName("a4") @Unfair @Step private mutating func clearInterestFlag(_ id: Int) {
        interested[Self.process(id)] = false
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(interested.keys) == Set(Process.allCases)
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
        holders.count <= 1 && Process.allCases.allSatisfy { process in
            let id = Self.number(process)
            let other = Self.number(Self.otherProcess(process))
            return interested[process] == flagShouldBeRaised(id)
                && (!holders.contains(id) || turn == process || !hasGivenPriority(other))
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
