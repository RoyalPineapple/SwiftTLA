// Lamport's Bakery variant observes ticket changes while waiting for a peer.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Bakery-Boulangerie/Boulanger.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Boulanger") @TLAModel
package struct BoulangerModel {
    @TLAName("N") package let processCount: Int
    @TLAName("MaxNat") package let maximumNatural: Int

    @TLAName("num") private(set) package var numbers: TotalMap<Int, Int>
    @TLAName("flag") private(set) package var choosing: TotalMap<Int, Bool>
    private(set) var unchecked: TotalMap<Int, Set<Int>>
    @TLAName("max") private(set) var maxima: TotalMap<Int, Int>
    @TLAName("nxt") private(set) var nextMembers: TotalMap<Int, Int>
    private(set) var previous: TotalMap<Int, Int>

    init(processCount: Int, maximumNatural: Int) {
        self.processCount = processCount
        self.maximumNatural = maximumNatural
        numbers = TotalMap(keys: 1...processCount, repeating: 0)
        choosing = TotalMap(keys: 1...processCount, repeating: false)
        unchecked = TotalMap(keys: 1...processCount, repeating: Set<Int>())
        maxima = TotalMap(keys: 1...processCount, repeating: 0)
        nextMembers = TotalMap(keys: 1...processCount, repeating: 1)
        previous = TotalMap(keys: 1...processCount, repeating: -1)
    }

    var processes: ClosedRange<Int> { 1...processCount }
    var tickets: ClosedRange<Int> { 0...maximumNatural }

    @Assumption var validMaximum: Bool { maximumNatural >= 0 }
    @Assumption var validPopulation: Bool { tickets.contains(processCount) }

    @TLAName("Boulanger") @Process
    private static func boulanger(@In(\Self.processes) id: Int) async throws {
        while true {
            try await waitToEnter(id)
            try await criticalSection(id)
            while try await releaseTicket(id) {}
        }
    }

    private func waitToEnter(_ id: Int) async throws {
        try await outside(id)
        try await beginChoosing(id)
        try await findMaximum(id)
        while try await chooseTicket(id) {}
        try await finishChoosing(id)
        while try await selectPeer(id) {
            while true {
                // A missing decision repeats w2, even if the same ticket was observed again.
                if let morePeers = try await waitForTicket(id) {
                    if morePeers { break } else { return }
                }
            }
        }
    }

    @TLAName("ncs")
    @Unfair @Step private func outside(_ id: Int) {}

    @TLAName("e1")
    @Step private mutating func beginChoosing(_ id: Int) throws -> Progress<Void> {
        // Upstream writes the flag non-atomically: `either { flag[self] := ~flag[self]; goto e1 }` lets a reader see
        // the flag flicker any number of times before the write settles.
        let flickers = try #oneOf([false, true])
        if flickers {
            choosing[id] = !choosing[id]
            return .pending
        } else {
            choosing[id] = true
            unchecked[id] = Set(processes).subtracting([id])
            maxima[id] = 0
            return .completed()
        }
    }

    @TLAName("e2")
    @Step private mutating func findMaximum(_ id: Int) throws -> Progress<Void> {
        if unchecked[id].isEmpty {
            return .completed()
        } else {
            let other = try #oneOf(unchecked[id])
            unchecked[id].remove(other)
            if numbers[other] > maxima[id] {
                maxima[id] = numbers[other]
            }
            return .pending
        }
    }

    @TLAName("e3")
    @Step private mutating func chooseTicket(_ id: Int) throws -> Bool {
        // The write to num is non-atomic in the same way: a reader may see any number before it settles.
        let flickers = try #oneOf([false, true])
        if flickers {
            let ticket = try #oneOf(tickets)
            numbers[id] = ticket
            return true
        } else {
            numbers[id] = maxima[id] + 1
            return false
        }
    }

    @TLAName("e4")
    @Step private mutating func finishChoosing(_ id: Int) throws -> Progress<Void> {
        let flickers = try #oneOf([false, true])
        if flickers {
            choosing[id] = !choosing[id]
            return .pending
        } else {
            choosing[id] = false
            unchecked[id] = numbers[id] == 1 ? Set(1..<id) : Set(processes).subtracting([id])
            return .completed()
        }
    }

    @TLAName("w1")
    @Step private mutating func selectPeer(_ id: Int) throws -> Bool {
        if unchecked[id].isEmpty {
            return false
        } else {
            let other = try #oneOf(unchecked[id])
            try #when(!choosing[other])
            nextMembers[id] = other
            previous[id] = -1
            return true
        }
    }

    @TLAName("w2")
    @Step private mutating func waitForTicket(_ id: Int) -> Bool? {
        let other = nextMembers[id]
        let mine = numbers[id]
        let theirs = numbers[other]
        let observed = previous[id]
        if theirs == 0 || mine < theirs || (mine == theirs && id < other) || (observed != -1 && theirs != observed) {
            unchecked[id].remove(other)
            return !unchecked[id].isEmpty
        } else {
            previous[id] = theirs
            return nil
        }
    }

    @TLAName("cs")
    @Step private func criticalSection(_ id: Int) {}

    @TLAName("exit")
    @Step private mutating func releaseTicket(_ id: Int) throws -> Bool {
        let flickers = try #oneOf([false, true])
        if flickers {
            let ticket = try #oneOf(tickets)
            numbers[id] = ticket
            return true
        } else {
            numbers[id] = 0
            return false
        }
    }

    @Constraint var withinTicketBound: Bool {
        numbers.values.allSatisfy { $0 < maximumNatural }
    }

    @TLAName("MutualExclusion") @Invariant var mutualExclusion: Bool {
        processes.filter { position[$0] == .criticalSection }.count <= 1
    }

    var members: Set<Int> { Set(processes) }

    var validState: Bool {
        Set(numbers.keys) == members && Set(choosing.keys) == members && Set(unchecked.keys) == members
            && Set(maxima.keys) == members && Set(nextMembers.keys) == members && Set(previous.keys) == members
            && numbers.values.allSatisfy { tickets.contains($0) }
            && unchecked.values.allSatisfy { $0.isSubset(of: members) }
            && maxima.values.allSatisfy { tickets.contains($0) }
            && nextMembers.values.allSatisfy { processes.contains($0) }
            && previous.values.allSatisfy { (-1...maximumNatural).contains($0) }
            && processes.allSatisfy { position[$0] != .finished }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { validState }

    @TLAName("Inv") @Invariant var inductiveInvariant: Bool {
        validState && processes.allSatisfy { id in
            let waiting = position[id] == .selectPeer || position[id] == .waitForTicket
            let critical = position[id] == .criticalSection
            let inactiveTicket = !(position[id] == .outside || position[id] == .beginChoosing
                || position[id] == .findMaximum) || numbers[id] == 0
            let activeTicket = !(position[id] == .finishChoosing || waiting || critical) || numbers[id] != 0
            let choosingFlag = !(position[id] == .findMaximum || position[id] == .chooseTicket) || choosing[id]
            let next = nextMembers[id]
            let distinctNext = position[id] != .waitForTicket || next != id
            let excludesSelf = !(waiting || position[id] == .findMaximum) || !unchecked[id].contains(id)
            let peerObserved = (position[next] == .findMaximum && !unchecked[next].contains(id))
                || position[next] == .chooseTicket
            let observedMaximum = !(position[id] == .waitForTicket && peerObserved) || maxima[next] >= numbers[id]
            let nextCompeting = position[next] == .finishChoosing || position[next] == .selectPeer
                || position[next] == .waitForTicket || position[next] == .criticalSection
            let changedTicket = position[id] == .waitForTicket && previous[id] != -1
                && previous[id] != numbers[next] && nextCompeting
            return inactiveTicket && activeTicket && choosingFlag && distinctNext && excludesSelf && observedMaximum
                && processes.allSatisfy { other in
                    let passed = waiting && !unchecked[id].contains(other)
                    let mine = numbers[id]
                    let theirs = numbers[other]
                    let idle = position[other] == .outside || position[other] == .beginChoosing
                        || position[other] == .releaseTicket
                    let laterMaximum = maxima[other] >= mine || (other > id && maxima[other] + 1 == mine)
                    let scanning = position[other] == .findMaximum && (unchecked[other].contains(id) || laterMaximum)
                    let selecting = position[other] == .chooseTicket && laterMaximum
                    let peerWaiting = position[other] == .selectPeer || position[other] == .waitForTicket
                    let laterTicket = mine < theirs || (mine == theirs && id < other)
                    let competing = (position[other] == .finishChoosing || peerWaiting) && laterTicket
                        && (!peerWaiting || unchecked[other].contains(id))
                    let firstTicket = mine == 1 && id < other
                    let before = mine > 0 && (idle || scanning || selecting || competing || firstTicket)
                    let requiresBefore = (other != id && (critical || passed)) || (other == next && changedTicket)
                    return !requiresBefore || before
                }
        }
    }
}
