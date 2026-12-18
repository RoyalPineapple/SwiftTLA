// Two processes use flags and a turn variable to coordinate entry to a critical section.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/Peterson.tla

import SwiftTLA
import SwiftTLAMacros

/// Peterson's two-process mutual-exclusion algorithm from the upstream
/// PlusCal auxiliary-variables collection.
@TLAModel(refinementTarget: true, named: "Peterson")
package struct PetersonModel {
    package enum Process: Int, CaseIterable {
        case one = 1
        case two = 2
    }

    package enum Location: String, CaseIterable {
        case outside = "a0"
        case raising = "a1"
        case yielding = "a2"
        case waiting = "a3"
        case critical = "cs"
        case clearing = "a4"
    }

    @TLAName("c") private(set) package var interested: [Process: Bool] = [Process.one: false, Process.two: false]
    private(set) package var turn: Process = .one
    @Control(refinementLabels: true) private(set) package var pc: [Int: Location] = [1: Location.outside, 2: Location.outside]

    static func processNumber(_ process: Process) -> Int { process == .one ? 1 : 2 }

    static func otherProcess(_ process: Process) -> Process { process == .one ? Process.two : Process.one }

    static func holdsLock(_ location: Location) -> Bool { location == .critical || location == .clearing }

    static func hasRaisedFlag(_ location: Location) -> Bool {
        location == .yielding || location == .waiting || Self.holdsLock(location)
    }

    static func hasGivenPriority(_ location: Location) -> Bool {
        location == .waiting || Self.holdsLock(location)
    }

    static func lockLocation(_ location: Location) -> String {
        location == .outside ? "l0" : (location == .critical ? "cs" : (location == .clearing ? "l2" : "l1"))
    }

    @Action("a0") mutating func noncriticalSection(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .outside)
        pc[number] = .raising
    }

    @Action("a1") mutating func raiseInterestFlag(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .raising)
        interested[process] = true
        pc[number] = .yielding
    }

    @Action("a2") mutating func giveOtherProcessPriority(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .yielding)
        turn = Self.otherProcess(process)
        pc[number] = .waiting
    }

    @Action("a3") mutating func awaitPermissionToEnter(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .waiting && (!interested[Self.otherProcess(process)]! || turn == process))
        pc[number] = .critical
    }

    @Action("cs") mutating func criticalSection(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .critical)
        pc[number] = .clearing
    }

    @Action("a4") mutating func clearInterestFlag(process: Process) throws {
        let number = Self.processNumber(process)
        try require(pc[number]! == .clearing)
        interested[process] = false
        pc[number] = .outside
    }

    @Invariant("TypeOK") var typeOK: Bool {
        Process.allCases.contains(turn)
            && Dictionary.all(from: Process.allCases, to: [true, false]).contains(interested)
            && Dictionary.all(from: 1...2, to: Location.allCases).contains(pc)
    }

    var holders: Set<Int> { Set(1...2).filter { number in Self.holdsLock(pc[number]!) } }

    @Invariant("Inv") var invariant: Bool {
        Process.allCases.allSatisfy { process in
            interested[process]! == Self.hasRaisedFlag(pc[Self.processNumber(process)]!)
        } && Process.allCases.allSatisfy { process in
            !Self.holdsLock(pc[Self.processNumber(process)]!) || turn == process
                || !Self.hasGivenPriority(pc[Self.processNumber(Self.otherProcess(process))]!)
        } && holders.count <= 1
    }

    var lockPC: [Int: String] {
        Dictionary(uniqueKeysWithValues: (1...2).map { number in (number, Self.lockLocation(pc[number]!)) })
    }

    @Refinement("LSpec") var lockRefinement: LockModel.Machine.RefinementState {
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
