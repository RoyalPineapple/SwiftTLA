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

    enum Move: CaseIterable {
        case sendZero, sendOne, decideZero, decideOne, proposeZero, proposeOne, proposeOwn, receiveOnly
    }

    @TLAName("N") package let population: Int
    @TLAName("T") package let tolerance: Int
    @TLAName("F") package let faultyCount: Int

    @TLAName("pc") private(set) package var phase: [Int: Phase]
    @TLAName("rcvd") private(set) package var received: [Int: Set<Vote>]
    private(set) package var sent: Set<Vote> = []

    init(population: Int, tolerance: Int, faultyCount: Int) {
        self.population = population
        self.tolerance = tolerance
        self.faultyCount = faultyCount
        phase = #anyOf(Dictionary.all(from: 1...(population - faultyCount), to: [Phase.v0, Phase.v1]))
        received = Dictionary(uniqueKeysWithValues: (1...(population - faultyCount)).map { process in
            (process, Set<Vote>())
        })
    }

    @Assumption var validPopulation: Bool {
        faultyCount >= 0 && tolerance >= faultyCount && population > 3 * tolerance
    }

    var correct: Set<Int> { Set(1...(population - faultyCount)) }
    var senders: Set<Int> { Set(1...population) }
    var faulty: Set<Int> { senders.filter { sender in sender > population - faultyCount } }
    var messages: Set<Vote> {
        Set(senders.flatMap { sender in [Vote(sender: sender, echo: Echo.zero), Vote(sender: sender, echo: Echo.one)] })
    }
    var byzantineVotes: Set<Vote> {
        Set(faulty.flatMap { sender in [Vote(sender: sender, echo: Echo.zero), Vote(sender: sender, echo: Echo.one)] })
    }
    var decideAt: Int { (population + 3 * tolerance) / 2 + 1 }
    var proposeAt: Int { (population - tolerance) / 2 + 1 }

    @TLAName("Step") @Action mutating func receiveAndAdvance(@In(\Self.correct) process: Int) throws {
        let inbox = try #oneOf(Set.all(subsetsOf: sent.union(byzantineVotes)))
        try #when(received[process]!.isSubset(of: inbox))
        received[process] = inbox
        let zeros = inbox.filter { vote in vote.echo == Echo.zero }.count
        let ones = inbox.filter { vote in vote.echo == Echo.one }.count
        let reachedQuorum = Set(inbox.map { vote in vote.sender }).count >= population - tolerance
        let previousPhase = phase[process]!
        let canDecide = reachedQuorum && (previousPhase == .s0 || previousPhase == .s1)
        let canPropose = canDecide && zeros < decideAt && ones < decideAt

        let move = try #oneOf(Move.allCases)

        switch move {
        case .sendZero:
            try #when(previousPhase == .v0)
            sent.insert(Vote(sender: process, echo: Echo.zero))
            phase[process] = .s0
        case .sendOne:
            try #when(previousPhase == .v1)
            sent.insert(Vote(sender: process, echo: Echo.one))
            phase[process] = .s1
        case .decideZero:
            try #when(canDecide && zeros >= decideAt)
            phase[process] = .d0
        case .decideOne:
            try #when(canDecide && ones >= decideAt)
            phase[process] = .d1
        case .proposeZero:
            try #when(canPropose && zeros >= proposeAt && ones < proposeAt)
            phase[process] = .u0
        case .proposeOne:
            try #when(canPropose && ones >= proposeAt && zeros < proposeAt)
            phase[process] = .u1
        case .proposeOwn:
            try #when(canPropose && zeros >= proposeAt && ones >= proposeAt)
            phase[process] = previousPhase == .s0 ? Phase.u0 : Phase.u1
        case .receiveOnly:
            break
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        sent.isSubset(of: messages)
            && Set(phase.keys) == correct && correct.allSatisfy { process in Phase.allCases.contains(phase[process]!) }
            && Set(received.keys) == correct
            && correct.allSatisfy { process in received[process]!.isSubset(of: messages) }
    }

    var decidedZero: Bool { correct.contains { process in phase[process]! == .d0 } }
    var decidedOne: Bool { correct.contains { process in phase[process]! == .d1 } }

    @TLAName("Lemma3_0") @Invariant var lemma3Zero: Bool { !decidedZero || !decidedOne }
    @TLAName("Lemma3_1") @Invariant var lemma3One: Bool { !decidedOne || !decidedZero }
    @TLAName("Lemma4_0") @Invariant var lemma4Zero: Bool {
        !decidedZero || !correct.contains { process in phase[process]! == .u1 }
    }
    @TLAName("Lemma4_1") @Invariant var lemma4One: Bool {
        !decidedOne || !correct.contains { process in phase[process]! == .u0 }
    }
}

package enum BoscoChecks {
    package typealias Run = BoscoModel.Machine.ValidationScenario

    package static let fourProcesses = Run.run("FourProcesses",
        configuration: .init(population: 4, tolerance: 1, faultyCount: 1),
        checking: [.TypeOK, .Lemma3_0, .Lemma3_1, .Lemma4_0, .Lemma4_1])

    package static let twoCorrectProcesses = Run.run("TwoCorrectProcesses",
        configuration: .init(population: 2, tolerance: 0, faultyCount: 0),
        checking: [.TypeOK, .Lemma3_0, .Lemma3_1, .Lemma4_0, .Lemma4_1])
}
