// Correct processes propose a bit and decide after receiving a quorum. A process may become Byzantine.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/cf1s-folklore/cf1s_folklore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "cf1s_folklore")
package struct OneStepByzantineConsensusModel {
    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", s0 = "S0", s1 = "S1", d0 = "D0", d1 = "D1", u0 = "U0", u1 = "U1", byz = "BYZ"
    }

    enum Move: CaseIterable {
        case receiveZero, receiveOne, proposeZero, proposeOne, decideZero, decideOne, fallback, becomeByzantine, stutter
    }

    @TLAName("N") @TLADomain(IntRange(1, through: 4)) package let processCount: Int
    @TLAName("T") @TLADomain(IntRange(0, through: 1)) package let faultTolerance: Int
    @TLAName("F") @TLADomain(IntRange(0, through: 1)) package let faultCount: Int

    private(set) package var pc: [Int: Phase]
    private(set) package var nSnt0 = 0
    private(set) package var nSnt1 = 0
    private(set) package var nSnt0F = 0
    private(set) package var nSnt1F = 0
    private(set) package var nFaulty = 0
    private(set) package var nRcvd0: [Int: Int]
    private(set) package var nRcvd1: [Int: Int]

    init(processCount: Int, faultTolerance: Int, faultCount: Int) {
        self.processCount = processCount
        self.faultTolerance = faultTolerance
        self.faultCount = faultCount
        pc = anyOf(Dictionary.all(from: 1...processCount, to: [Phase.v0, Phase.v1]))
        nRcvd0 = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, 0) })
        nRcvd1 = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, 0) })
    }

    @Assumption var validFaultThreshold: Bool {
        processCount > 3 * faultTolerance && faultTolerance >= faultCount && faultCount >= 0
    }

    var processes: Set<Int> { Set(1...processCount) }
    var quorum: Int { processCount - faultTolerance }
    var counts: ClosedRange<Int> { 0...processCount }

    @TLAName("Next") @Action mutating func next() throws {
        let process = try oneOf(processes)
        let phase = pc[process]!
        let receivedZero = nRcvd0[process]!
        let receivedOne = nRcvd1[process]!
        let canDecide = (phase == .s0 || phase == .s1) && receivedZero + receivedOne >= quorum

        let move = try oneOf(Move.allCases)

        switch move {
        case .receiveZero:
            try require(receivedZero < nSnt0 + nSnt0F)
            nRcvd0[process]! += 1
        case .receiveOne:
            try require(receivedOne < nSnt1 + nSnt1F)
            nRcvd1[process]! += 1
        case .proposeZero:
            try require(phase == .v0)
            pc[process] = .s0
            nSnt0 += 1
        case .proposeOne:
            try require(phase == .v1)
            pc[process] = .s1
            nSnt1 += 1
        case .decideZero:
            try require(canDecide && receivedZero >= quorum)
            pc[process] = .d0
        case .decideOne:
            try require(canDecide && receivedOne >= quorum)
            pc[process] = .d1
        case .fallback:
            try require(canDecide && receivedZero < quorum && receivedOne < quorum)
            pc[process] = phase == .s0 ? Phase.u0 : Phase.u1
        case .becomeByzantine:
            // With at most one fault, the published V1 branch requires nSnt0F' to be both 0 and 1.
            try require(nFaulty < faultCount && phase != .byz && phase != .v1)
            pc[process] = .byz
            nFaulty += 1
            if phase == .v0 {
                nSnt0F += 1
            }
        case .stutter:
            break
        }
    }

    // Faulty is the only branch that increments the fault count.
    @Fairness var progress: FairnessRule<Action> { .weak(.next, preserving: nFaulty) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        counts.contains(nSnt0) && counts.contains(nSnt1) && counts.contains(nSnt0F) && counts.contains(nSnt1F)
            && (0...faultCount).contains(nFaulty)
            && Dictionary.all(from: processes, to: Phase.allCases).contains(pc)
            && Dictionary.all(from: processes, to: counts).contains(nRcvd0)
            && Dictionary.all(from: processes, to: counts).contains(nRcvd1)
    }

    var zeroOnly: Bool {
        processes.allSatisfy { process in
            pc[process]! != .u0 && pc[process]! != .u1 && pc[process]! != .d1
        }
    }
    var oneOnly: Bool {
        processes.allSatisfy { process in
            pc[process]! != .u0 && pc[process]! != .u1 && pc[process]! != .d0
        }
    }

    @TLAName("OneStep0_Ltl") @Temporal var oneStepZero: TemporalProperty {
        .conditional(processes.allSatisfy { process in pc[process]! == .v0 },
            then: .always(zeroOnly), else: .always(true))
    }
    @TLAName("OneStep1_Ltl") @Temporal var oneStepOne: TemporalProperty {
        .conditional(processes.allSatisfy { process in pc[process]! == .v1 },
            then: .eventually(oneOnly), else: .always(true))
    }
}

package enum OneStepByzantineConsensusChecks {
    package typealias Run = OneStepByzantineConsensusModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(processCount: 4, faultTolerance: 1, faultCount: 1),
                     checking: [.TypeOK, .OneStep0_Ltl, .OneStep1_Ltl])
        }
    }
}
