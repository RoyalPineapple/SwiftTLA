// Lamport's Bakery algorithm, checked from its ordinary Init under Spec.
// Upstream MCBakery selects ISpec, which starts from every state satisfying Inv. A model's `init` chooses each field on
// its own and every process starts at its first step, so this port starts where Init does and checks Inv on each
// reachable state instead. The comparison case uses bakery/MCBakerySpec.cfg, MCBakery.cfg with SPECIFICATION Spec.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Bakery-Boulangerie/Bakery.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Bakery") @TLAModel
package struct BakeryModel {
    @TLAName("N") package let processCount: Int
    @TLAName("MaxNat") package let maximumNatural: Int

    @TLAName("num") private(set) package var numbers: [Int: Int]
    @TLAName("flag") private(set) package var choosing: [Int: Bool]
    private(set) var unchecked: [Int: Set<Int>]
    @TLAName("max") private(set) var maxima: [Int: Int]
    @TLAName("nxt") private(set) var nextMembers: [Int: Int]

    init(processCount: Int, maximumNatural: Int) {
        self.processCount = processCount
        self.maximumNatural = maximumNatural
        numbers = Dictionary(uniqueKeysWithValues: (1..<processCount + 1).map { ($0, 0) })
        choosing = Dictionary(uniqueKeysWithValues: (1..<processCount + 1).map { ($0, false) })
        unchecked = Dictionary(uniqueKeysWithValues: (1..<processCount + 1).map { ($0, Set<Int>()) })
        maxima = Dictionary(uniqueKeysWithValues: (1..<processCount + 1).map { ($0, 0) })
        nextMembers = Dictionary(uniqueKeysWithValues: (1..<processCount + 1).map { ($0, 1) })
    }

    var processes: Range<Int> { 1..<processCount + 1 }
    var tickets: ClosedRange<Int> { 0...maximumNatural }

    @Assumption var validMaximum: Bool { maximumNatural >= 0 }
    @Assumption var validPopulation: Bool { tickets.contains(processCount) }

    @Fair @TLAName("Bakery") @Process
    private static func baker(@In(\Self.processes) id: Int) async throws {
        while true {
            try await outside(id)
            try await beginChoosing(id)
            let maximum = try await findMaximum(id)
            try await chooseTicket(id, above: maximum)
            try await finishChoosing(id)
            while let peer = try await selectPeer(id) {
                try await waitForTicket(id, peer: peer)
            }
            try await criticalSection(id)
            try await releaseTicket(id)
        }
    }

    @TLAName("ncs")
    @Unfair @Step private func outside(_ id: Int) {}

    @TLAName("e1")
    @Step private mutating func beginChoosing(_ id: Int) throws -> Progress<Void> {
        let retry = try #oneOf(Set([false, true]))
        if retry {
            choosing[id] = !choosing[id]!
            return .pending
        } else {
            choosing[id] = true
            unchecked[id] = Set(processes).subtracting([id])
            maxima[id] = 0
            return .completed()
        }
    }

    @TLAName("e2")
    @Step private mutating func findMaximum(_ id: Int) throws -> Progress<Int> {
        if unchecked[id]!.isEmpty {
            return .completed(maxima[id]!)
        } else {
            let other = try #oneOf(unchecked[id]!)
            unchecked[id]!.remove(other)
            if numbers[other]! > maxima[id]! {
                maxima[id] = numbers[other]!
            }
            return .pending
        }
    }

    @TLAName("e3")
    @Step private mutating func chooseTicket(_ id: Int, above maximum: Int) throws -> Progress<Void> {
        let retry = try #oneOf(Set([false, true]))
        let ticket = try #oneOf(tickets)
        if retry {
            numbers[id] = ticket
            return .pending
        } else {
            try #when(ticket > maximum)
            numbers[id] = ticket
            return .completed()
        }
    }

    @TLAName("e4")
    @Step private mutating func finishChoosing(_ id: Int) throws -> Progress<Void> {
        let retry = try #oneOf(Set([false, true]))
        if retry {
            choosing[id] = !choosing[id]!
            return .pending
        } else {
            choosing[id] = false
            unchecked[id] = Set(processes).subtracting([id])
            return .completed()
        }
    }

    @TLAName("w1")
    @Step private mutating func selectPeer(_ id: Int) throws -> Int? {
        if unchecked[id]!.isEmpty {
            return nil
        } else {
            let other = try #oneOf(unchecked[id]!)
            nextMembers[id] = other
            try #when(!choosing[other]!)
            return nextMembers[id]!
        }
    }

    @TLAName("w2")
    @Step private mutating func waitForTicket(_ id: Int, peer other: Int) throws {
        let mine = numbers[id]!
        let theirs = numbers[other]!
        try #when(theirs == 0 || mine < theirs || (mine == theirs && id < other))
        unchecked[id]!.remove(other)
    }

    @TLAName("cs")
    @Step private func criticalSection(_ id: Int) {}

    @TLAName("exit")
    @Step private mutating func releaseTicket(_ id: Int) throws -> Progress<Void> {
        let retry = try #oneOf(Set([false, true]))
        if retry {
            let ticket = try #oneOf(tickets)
            numbers[id] = ticket
            return .pending
        } else {
            numbers[id] = 0
            return .completed()
        }
    }

    @TLAName("MutualExclusion") @Invariant var mutualExclusion: Bool {
        processes.allSatisfy { first in
            processes.allSatisfy { second in
                first == second || !(position[first] == .criticalSection && position[second] == .criticalSection)
            }
        }
    }

    // Upstream `f \in [Procs -> T]`, written as its definition `DOMAIN f = Procs /\ \A p \in Procs : f[p] \in T`, so a check
    // tests each value against its domain instead of building every function of `[Procs -> T]` for each candidate state.
    var validState: Bool {
        Set(numbers.keys) == Set(processes) && Set(choosing.keys) == Set(processes) && Set(unchecked.keys) == Set(processes)
            && Set(maxima.keys) == Set(processes) && Set(nextMembers.keys) == Set(processes)
            && processes.allSatisfy { id in
                tickets.contains(numbers[id]!)
                    && unchecked[id]!.isSubset(of: Set(processes)) && tickets.contains(maxima[id]!)
                    && processes.contains(nextMembers[id]!)
            }
            && processes.allSatisfy { id in
                position[id] == .outside || position[id] == .beginChoosing
                    || position[id] == .findMaximum || position[id] == .chooseTicket
                    || position[id] == .finishChoosing || position[id] == .selectPeer
                    || position[id] == .waitForTicket || position[id] == .criticalSection
                    || position[id] == .releaseTicket
            }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { validState }

    @TLAName("Inv") @Invariant var inductiveInvariant: Bool {
        validState && processes.allSatisfy { id in
            let waiting = position[id] == .selectPeer || position[id] == .waitForTicket
            let critical = position[id] == .criticalSection
            let activeTicket = !(position[id] == .finishChoosing || waiting || critical) || numbers[id]! != 0
            let choosingFlag = !(position[id] == .findMaximum || position[id] == .chooseTicket) || choosing[id]!
            let next = nextMembers[id]!
            let distinctNext = position[id] != .waitForTicket || next != id
            let excludesSelf = !waiting || !unchecked[id]!.contains(id)
            let peerObserved = (position[next] == .findMaximum && !unchecked[next]!.contains(id))
                || position[next] == .chooseTicket
            let observedMaximum = !(position[id] == .waitForTicket && peerObserved) || maxima[next]! >= numbers[id]!
            return activeTicket && choosingFlag && distinctNext && excludesSelf && observedMaximum
                && processes.allSatisfy { other in
                    let passed = waiting && !unchecked[id]!.contains(other)
                    let mine = numbers[id]!
                    let theirs = numbers[other]!
                    let idle = position[other] == .outside || position[other] == .beginChoosing
                        || position[other] == .releaseTicket
                    let scanning = position[other] == .findMaximum
                        && (unchecked[other]!.contains(id) || maxima[other]! >= mine)
                    let selecting = position[other] == .chooseTicket && maxima[other]! >= mine
                    let peerWaiting = position[other] == .selectPeer || position[other] == .waitForTicket
                    let laterTicket = mine < theirs || (mine == theirs && id < other)
                    let competing = (position[other] == .finishChoosing || peerWaiting) && laterTicket
                        && (!peerWaiting || unchecked[other]!.contains(id))
                    let before = mine > 0 && (idle || scanning || selecting || competing)
                    return !(other != id && (critical || passed)) || before
                }
        }
    }
}

package enum BakeryChecks {
    package typealias Run = BakeryModel.Machine.ValidationScenario

    package static let mcBakery = run("MCBakery", .init(processCount: 2, maximumNatural: 2))
    package static let oneProcess = run("OneProcess", .init(processCount: 1, maximumNatural: 1))

    private static func run(_ name: String, _ configuration: BakeryModel.Configuration) -> Run {
        .run(name, configuration: configuration,
             checking: [.MutualExclusion, .TypeOK, .Inv],
             deadlock: nil)
    }
}
