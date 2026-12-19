// Two processes acquire and release a lock that grants exclusive access to a critical section.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/Lock.tla

import SwiftTLA
import SwiftTLAMacros

/// The two-process lock example from the PlusCal auxiliary-variables
/// collection. `l2` returns to `l0`, mirroring the source loop.
@TLAName("Lock") @TLAModel(refinementTarget: true)
package struct LockModel {
    private(set) package var lock = 1

    @TLAName("proc") @Process
    private static func proc(@In(1...2) id: Int) async throws {
        while true {
            try await waitOutside(id)
            try await acquireLock(id)
            try await useCriticalSection(id)
            try await releaseLock(id)
        }
    }

    @TLAName("l0") @Step private func waitOutside(_ id: Int) {}

    @TLAName("l1") @Step private mutating func acquireLock(_ id: Int) throws {
        try #when(lock == 1)
        lock = 0
    }

    @TLAName("cs") @Step private func useCriticalSection(_ id: Int) {}

    @TLAName("l2") @Step private mutating func releaseLock(_ id: Int) {
        lock = 1
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { (0...1).contains(lock) }

    var holders: Set<Int> {
        Set(1...2).filter { id in position[id] == .useCriticalSection || position[id] == .releaseLock }
    }

    @TLAName("LockInv") @Invariant var lockInvariant: Bool {
        holders.count <= 1 && (holders.isEmpty || lock == 0)
    }
}

package enum LockChecks {
    package typealias Run = LockModel.Machine.ValidationScenario

    package static let twoProcess = Run.run("twoProcess",
        label: "Lock",
        checking: [.TypeOK, .LockInv])

    package static let scenarios = [twoProcess]
}
