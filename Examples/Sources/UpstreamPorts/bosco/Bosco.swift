// A process broadcasts its proposal, then counts distinct senders before deciding or passing a value to consensus.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/bosco/bosco.tla
// APbosco imports the same protocol and selects the same five invariants.
import SwiftTLA
import SwiftTLAMacros

@TLAName("bosco") @TLAModel
package struct BoscoModel {
    package enum Echo: String, CaseIterable, Sendable {
        case zero = "ECHO0", one = "ECHO1"
    }

    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", s0 = "S0", s1 = "S1", d0 = "D0", d1 = "D1", u0 = "U0", u1 = "U1"
    }

    package struct Vote: Hashable {
        package let sender: Int
        package let echo: Echo
    }

    @TLAName("N") package let population: Int
    @TLAName("T") package let tolerance: Int
    @TLAName("F") package let faultyCount: Int

    @TLAName("pc") private(set) package var phase: TotalMap<Int, Phase>
    @TLAName("rcvd") private(set) package var received: TotalMap<Int, Set<Vote>>
    private(set) package var sent: Set<Vote> = []

    init(population: Int, tolerance: Int, faultyCount: Int) {
        self.population = population
        self.tolerance = tolerance
        self.faultyCount = faultyCount
        phase = #anyOf(TotalMap.all(from: 1...(population - faultyCount), to: [Phase.v0, Phase.v1]))
        received = TotalMap(keys: 1...(population - faultyCount), repeating: Set<Vote>())
    }

    @Assumption var validPopulation: Bool {
        faultyCount >= 0 && tolerance >= faultyCount && population > 3 * tolerance
    }

    var correct: Set<Int> { Set(1...(population - faultyCount)) }
    var senders: Set<Int> { Set(1...population) }
    var faulty: Set<Int> { senders.filter { sender in sender > population - faultyCount } }
    var byzantineVotes: Set<Vote> {
        Set(faulty.flatMap { sender in [Vote(sender: sender, echo: Echo.zero), Vote(sender: sender, echo: Echo.one)] })
    }
    var decideAt: Int { (population + 3 * tolerance) / 2 + 1 }
    var proposeAt: Int { (population - tolerance) / 2 + 1 }

    @TLAName("Step") @Action mutating func receiveAndAdvance(@In(\Self.correct) process: Int) throws {
        let previous = received[process]
        let available = sent.union(byzantineVotes).subtracting(previous)
        let arrivals = try #oneOf(Set.all(subsetsOf: available))
        let inbox = previous.union(arrivals)
        // A delivery can also advance the protocol by one step.
        if try #oneOf([true, false]) {
            let current = phase[process]
            if current == .v0 || current == .v1 {
                let vote = current == .v0 ? Echo.zero : Echo.one
                sent.insert(Vote(sender: process, echo: vote))
                phase[process] = current == .v0 ? Phase.s0 : Phase.s1
            } else {
                try #when(current == .s0 || current == .s1)
                try #when(Set(inbox.map { $0.sender }).count >= population - tolerance)
                let zeros = inbox.filter { $0.echo == .zero }.count
                let ones = inbox.count - zeros
                if zeros >= decideAt {
                    phase[process] = .d0
                } else if ones >= decideAt {
                    phase[process] = .d1
                } else {
                    try #when(zeros >= proposeAt || ones >= proposeAt)
                    if zeros >= proposeAt && ones >= proposeAt {
                        phase[process] = current == .s0 ? Phase.u0 : Phase.u1
                    } else {
                        phase[process] = zeros >= proposeAt ? Phase.u0 : Phase.u1
                    }
                }
            }
        }
        received[process] = inbox
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let members = senders
        return sent.allSatisfy { members.contains($0.sender) }
            && Set(phase.keys) == correct
            && Set(received.keys) == correct
            && received.values.allSatisfy { inbox in inbox.allSatisfy { members.contains($0.sender) } }
    }

    var decidedZero: Bool { phase.values.contains(.d0) }
    var decidedOne: Bool { phase.values.contains(.d1) }

    @TLAName("Lemma3_0") @Invariant var lemma3Zero: Bool { !decidedZero || !decidedOne }
    @TLAName("Lemma3_1") @Invariant var lemma3One: Bool { !decidedOne || !decidedZero }
    @TLAName("Lemma4_0") @Invariant var lemma4Zero: Bool {
        !decidedZero || !correct.contains { process in phase[process] == .u1 }
    }
    @TLAName("Lemma4_1") @Invariant var lemma4One: Bool {
        !decidedOne || !correct.contains { process in phase[process] == .u0 }
    }
}
