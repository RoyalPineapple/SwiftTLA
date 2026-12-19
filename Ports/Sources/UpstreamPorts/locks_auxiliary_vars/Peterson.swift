// Two processes use flags and a turn variable to coordinate entry to a critical section.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/Peterson.tla

import SwiftTLA
import SwiftTLAMacros

/// Peterson's two-process mutual-exclusion algorithm from the upstream
/// PlusCal auxiliary-variables collection.
@TLAName("Peterson") @TLAModel(refinementTarget: true)
package struct PetersonModel {
    package enum Process: Int, CaseIterable {
        case one = 1
        case two = 2
    }

    @TLAName("c") private(set) package var interested: [Process: Bool] = [Process.one: false, Process.two: false]
    private(set) package var turn: Process = .one

    static func process(_ id: Int) -> Process { id == 1 ? Process.one : Process.two }

    static func number(_ process: Process) -> Int { process == .one ? 1 : 2 }

    static func otherProcess(_ process: Process) -> Process { process == .one ? Process.two : Process.one }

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

    @TLAName("a0") @Step private func noncriticalSection(_ id: Int) {}

    @TLAName("a1") @Step private mutating func raiseInterestFlag(_ id: Int) {
        interested[Self.process(id)] = true
    }

    @TLAName("a2") @Step private mutating func giveOtherProcessPriority(_ id: Int) {
        turn = Self.otherProcess(Self.process(id))
    }

    @TLAName("a3") @Step private mutating func awaitPermissionToEnter(_ id: Int) throws {
        let process = Self.process(id)
        try #when(!interested[Self.otherProcess(process)]! || turn == process)
    }

    @TLAName("cs") @Step private func criticalSection(_ id: Int) {}

    @TLAName("a4") @Step private mutating func clearInterestFlag(_ id: Int) {
        interested[Self.process(id)] = false
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Process.allCases.contains(turn)
            && Set(interested.keys) == Set(Process.allCases)
            && Process.allCases.allSatisfy { process in Set([true, false]).contains(interested[process]!) }
    }

    /// The processes in `cs` or `a4`.
    var holders: Set<Int> {
        Set(1...2).filter { id in position[id] == .criticalSection || position[id] == .clearInterestFlag }
    }

    /// The processes in `a2`, `a3`, `cs` or `a4`: those whose flag is raised.
    var raisedFlags: Set<Int> {
        Set(1...2).filter { id in
            position[id] == .giveOtherProcessPriority || position[id] == .awaitPermissionToEnter
                || position[id] == .criticalSection || position[id] == .clearInterestFlag
        }
    }

    /// The processes in `a3`, `cs` or `a4`: those that gave the other process priority.
    var givenPriority: Set<Int> {
        Set(1...2).filter { id in
            position[id] == .awaitPermissionToEnter || position[id] == .criticalSection || position[id] == .clearInterestFlag
        }
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        Process.allCases.allSatisfy { process in
            interested[process]! == raisedFlags.contains(Self.number(process))
        } && Process.allCases.allSatisfy { process in
            !holders.contains(Self.number(process)) || turn == process
                || !givenPriority.contains(Self.number(Self.otherProcess(process)))
        } && holders.count <= 1
    }

    var lockPC: [Int: String] {
        Dictionary(uniqueKeysWithValues: (1...2).map { id in
            (id, position[id] == .noncriticalSection ? "l0"
                : (position[id] == .criticalSection ? "cs" : (position[id] == .clearInterestFlag ? "l2" : "l1")))
        })
    }

    @TLAName("LSpec") @Refinement var lockRefinement: LockModel.Machine.RefinementState {
        .init(lock: holders.isEmpty ? 1 : 0, pc: lockPC)
    }
}

package enum PetersonChecks {
    package typealias Run = PetersonModel.Machine.ValidationScenario

    package static let safety = Run.run("safety",
        label: "PetersonSafety",
        checking: [.TypeOK, .Inv])

    package static let published = Run.run("published",
        label: "Peterson",
        checking: [.TypeOK, .Inv, .LSpec])

    package static let scenarios = [safety, published]
}
