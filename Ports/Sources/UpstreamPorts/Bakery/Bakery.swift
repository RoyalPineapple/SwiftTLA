// Lamport's Bakery algorithm, checked from all states satisfying its inductive invariant.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Bakery-Boulangerie/Bakery.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "Bakery")
package struct BakeryModel {
    @TLAName("N") package let processCount: Int
    @TLAName("MaxNat") package let maximumNatural: Int

    @TLAName("num") package var numbers: [Int: Int]
    @TLAName("flag") package var choosing: [Int: Bool]
    @Control var unchecked: [Int: Set<Int>]
    @Control @TLAName("max") var maxima: [Int: Int]
    @Control @TLAName("nxt") var nextMembers: [Int: Int]

    init(processCount: Int, maximumNatural: Int) {
        self.processCount = processCount
        self.maximumNatural = maximumNatural
        numbers = anyOf(Dictionary.all(from: 1...processCount, to: 0...maximumNatural))
        choosing = anyOf(Dictionary.all(from: 1...processCount, to: Set([false, true])))
        unchecked = anyOf(Dictionary.all(from: 1...processCount, to: Set.all(subsetsOf: 1...processCount)))
        maxima = anyOf(Dictionary.all(from: 1...processCount, to: 0...maximumNatural))
        nextMembers = anyOf(Dictionary.all(from: 1...processCount, to: 1...processCount))
    }

    var processes: ClosedRange<Int> { 1...processCount }
    var tickets: ClosedRange<Int> { 0...maximumNatural }

    @Assumption var validMaximum: Bool { maximumNatural >= 0 }
    @Assumption var validPopulation: Bool { tickets.contains(processCount) }

    @Process("Bakery")
    static func baker(@In(\Self.processes) id: Int) async throws {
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
    func outside(_ id: Int) {}

    @TLAName("e1")
    mutating func beginChoosing(_ id: Int) throws -> Progress<Void> {
        let retry = try oneOf(Set([false, true]))
        if retry {
            choosing[id] = !choosing[id]!
            return .pending
        } else {
            choosing[id] = true
            unchecked[id] = Set(processes).subtracting(Set([id]))
            maxima[id] = 0
            return .completed()
        }
    }

    @TLAName("e2")
    mutating func findMaximum(_ id: Int) throws -> Progress<Int> {
        if unchecked[id]!.isEmpty {
            return .completed(maxima[id]!)
        } else {
            let other = try oneOf(unchecked[id]!)
            unchecked[id]!.remove(other)
            if numbers[other]! > maxima[id]! {
                maxima[id] = numbers[other]!
            }
            return .pending
        }
    }

    @TLAName("e3")
    mutating func chooseTicket(_ id: Int, above maximum: Int) throws -> Progress<Void> {
        let retry = try oneOf(Set([false, true]))
        let ticket = try oneOf(tickets)
        if retry {
            numbers[id] = ticket
            return .pending
        } else {
            try require(ticket > maximum)
            numbers[id] = ticket
            return .completed()
        }
    }

    @TLAName("e4")
    mutating func finishChoosing(_ id: Int) throws -> Progress<Void> {
        let retry = try oneOf(Set([false, true]))
        if retry {
            choosing[id] = !choosing[id]!
            return .pending
        } else {
            choosing[id] = false
            unchecked[id] = Set(processes).subtracting(Set([id]))
            return .completed()
        }
    }

    @TLAName("w1")
    mutating func selectPeer(_ id: Int) throws -> Int? {
        if unchecked[id]!.isEmpty {
            return nil
        } else {
            let other = try oneOf(unchecked[id]!)
            nextMembers[id] = other
            try require(!choosing[other]!)
            return nextMembers[id]!
        }
    }

    @TLAName("w2")
    mutating func waitForTicket(_ id: Int, peer other: Int) throws {
        let mine = numbers[id]!
        let theirs = numbers[other]!
        try require(theirs == 0 || mine < theirs || (mine == theirs && id < other))
        unchecked[id]!.remove(other)
    }

    @TLAName("cs")
    func criticalSection(_ id: Int) {}

    @TLAName("exit")
    mutating func releaseTicket(_ id: Int) throws -> Progress<Void> {
        let retry = try oneOf(Set([false, true]))
        if retry {
            let ticket = try oneOf(tickets)
            numbers[id] = ticket
            return .pending
        } else {
            numbers[id] = 0
            return .completed()
        }
    }

    @Fairness var fairScheduling: FairnessRule<Action> {
        .weakForEachProcess(excluding: [.outside])
    }

    @Invariant("MutualExclusion") var mutualExclusion: Bool {
        processes.allSatisfy { first in
            processes.allSatisfy { second in
                first == second || !(position(of: first) == .criticalSection && position(of: second) == .criticalSection)
            }
        }
    }

    var validState: Bool {
        Dictionary.all(from: processes, to: tickets).contains(numbers)
            && Dictionary.all(from: processes, to: Set([false, true])).contains(choosing)
            && Dictionary.all(from: processes, to: Set.all(subsetsOf: processes)).contains(unchecked)
            && Dictionary.all(from: processes, to: tickets).contains(maxima)
            && Dictionary.all(from: processes, to: processes).contains(nextMembers)
            && processes.allSatisfy { id in
                position(of: id) == .outside || position(of: id) == .beginChoosing
                    || position(of: id) == .findMaximum || position(of: id) == .chooseTicket
                    || position(of: id) == .finishChoosing || position(of: id) == .selectPeer
                    || position(of: id) == .waitForTicket || position(of: id) == .criticalSection
                    || position(of: id) == .releaseTicket
            }
    }

    @Invariant("TypeOK") var typeOK: Bool { validState }

    @SwiftTLAMacros.Initial
    @Invariant("Inv") var inductiveInvariant: Bool {
        validState && processes.allSatisfy { id in
            let waiting = position(of: id) == .selectPeer || position(of: id) == .waitForTicket
            let critical = position(of: id) == .criticalSection
            let activeTicket = !(position(of: id) == .finishChoosing || waiting || critical) || numbers[id]! != 0
            let choosingFlag = !(position(of: id) == .findMaximum || position(of: id) == .chooseTicket) || choosing[id]!
            let next = nextMembers[id]!
            let distinctNext = position(of: id) != .waitForTicket || next != id
            let excludesSelf = !waiting || !unchecked[id]!.contains(id)
            let peerObserved = (position(of: next) == .findMaximum && !unchecked[next]!.contains(id))
                || position(of: next) == .chooseTicket
            let observedMaximum = !(position(of: id) == .waitForTicket && peerObserved) || maxima[next]! >= numbers[id]!
            return activeTicket && choosingFlag && distinctNext && excludesSelf && observedMaximum
                && processes.allSatisfy { other in
                    let passed = waiting && !unchecked[id]!.contains(other)
                    let mine = numbers[id]!
                    let theirs = numbers[other]!
                    let idle = position(of: other) == .outside || position(of: other) == .beginChoosing
                        || position(of: other) == .releaseTicket
                    let scanning = position(of: other) == .findMaximum
                        && (unchecked[other]!.contains(id) || maxima[other]! >= mine)
                    let selecting = position(of: other) == .chooseTicket && maxima[other]! >= mine
                    let peerWaiting = position(of: other) == .selectPeer || position(of: other) == .waitForTicket
                    let laterTicket = mine < theirs || (mine == theirs && id < other)
                    let competing = (position(of: other) == .finishChoosing || peerWaiting) && laterTicket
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
             deadlock: nil,
             behavior: .initialAndNext)
    }
}
