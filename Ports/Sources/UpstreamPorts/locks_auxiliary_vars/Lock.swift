// Two processes acquire and release a lock that grants exclusive access to a critical section.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/Lock.tla

import SwiftTLA
import SwiftTLAMacros

/// The two-process lock example from the PlusCal auxiliary-variables
/// collection. `l2` explicitly returns to `l0`, mirroring the source loop.
@TLAModel(refinementTarget: true, named: "Lock")
package struct LockModel {
    package enum Process: Int, CaseIterable {
        case one = 1
        case two = 2
    }

    package enum Location: String, CaseIterable {
        case outside = "l0"
        case waiting = "l1"
        case critical = "cs"
        case releasing = "l2"
    }

    private(set) package var lock = 1
    @Control(refinementLabels: true) private(set) package var pc: [Int: Location] = [1: Location.outside, 2: Location.outside]

    static func processNumber(_ process: Process) -> Int { process == .one ? 1 : 2 }

    @Action("l0") mutating func waitOutside(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .outside)
        pc[number] = .waiting
    }

    @Action("l1") mutating func acquireLock(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .waiting && lock == 1)
        lock = 0
        pc[number] = .critical
    }

    @Action("cs") mutating func useCriticalSection(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .critical)
        pc[number] = .releasing
    }

    @Action("l2") mutating func releaseLock(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .releasing)
        lock = 1
        pc[number] = .outside
    }

    @Invariant("TypeOK") var typeOK: Bool {
        (0...1).contains(lock) && Dictionary.all(from: 1...2, to: Location.allCases).contains(pc)
    }

    var holders: Set<Int> { Set(1...2).filter { number in pc[number]! == .critical || pc[number]! == .releasing } }

    @Invariant("LockInv") var lockInvariant: Bool {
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
