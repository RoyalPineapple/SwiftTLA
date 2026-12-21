// Correct processes propose a bit and decide after receiving a quorum. A process may become Byzantine.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/cf1s-folklore/cf1s_folklore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("cf1s_folklore") @TLAModel
package struct OneStepByzantineConsensusModel {
    package enum Phase: String, CaseIterable, Sendable {
        case initialZero = "V0", initialOne = "V1"
        case sentZero = "S0", sentOne = "S1"
        case decidedZero = "D0", decidedOne = "D1"
        case fallbackZero = "U0", fallbackOne = "U1"
        case byzantine = "BYZ"
    }

    enum Move: CaseIterable {
        case receiveZero, receiveOne, proposeZero, proposeOne, decideZero, decideOne, fallback, becomeByzantine, stutter
    }

    @TLAName("N") package let processCount: Int
    @TLAName("T") package let faultTolerance: Int
    @TLAName("F") package let faultCount: Int

    @TLAName("pc") private(set) package var phases: TotalMap<Int, Phase>
    @TLAName("nSnt0") private(set) package var zerosSent = 0
    @TLAName("nSnt1") private(set) package var onesSent = 0
    @TLAName("nSnt0F") private(set) package var faultyZeros = 0
    @TLAName("nSnt1F") private(set) package var faultyOnes = 0
    @TLAName("nFaulty") private(set) package var faultyCount = 0
    @TLAName("nRcvd0") private(set) package var zerosReceived: TotalMap<Int, Int>
    @TLAName("nRcvd1") private(set) package var onesReceived: TotalMap<Int, Int>

    init(processCount: Int, faultTolerance: Int, faultCount: Int) {
        self.processCount = processCount
        self.faultTolerance = faultTolerance
        self.faultCount = faultCount
        phases = #anyOf(TotalMap.all(from: 1...processCount, to: [Phase.initialZero, Phase.initialOne]))
        zerosReceived = TotalMap(keys: 1...processCount, repeating: 0)
        onesReceived = TotalMap(keys: 1...processCount, repeating: 0)
    }

    @Assumption var validFaultThreshold: Bool {
        processCount > 3 * faultTolerance && faultTolerance >= faultCount && faultCount >= 0
    }

    var processes: Set<Int> { Set(1...processCount) }
    var quorum: Int { processCount - faultTolerance }
    var counts: ClosedRange<Int> { 0...processCount }

    @TLAName("Next") @Action mutating func next() throws {
        let process = try #oneOf(processes)
        let phase = phases[process]
        let receivedZero = zerosReceived[process]
        let receivedOne = onesReceived[process]
        let canDecide = (phase == .sentZero || phase == .sentOne) && receivedZero + receivedOne >= quorum

        let move = try #oneOf(Move.allCases)

        switch move {
        case .receiveZero:
            try #when(receivedZero < zerosSent + faultyZeros)
            zerosReceived[process] += 1
        case .receiveOne:
            try #when(receivedOne < onesSent + faultyOnes)
            onesReceived[process] += 1
        case .proposeZero:
            try #when(phase == .initialZero)
            phases[process] = .sentZero
            zerosSent += 1
        case .proposeOne:
            try #when(phase == .initialOne)
            phases[process] = .sentOne
            onesSent += 1
        case .decideZero:
            try #when(canDecide && receivedZero >= quorum)
            phases[process] = .decidedZero
        case .decideOne:
            try #when(canDecide && receivedOne >= quorum)
            phases[process] = .decidedOne
        case .fallback:
            try #when(canDecide && receivedZero < quorum && receivedOne < quorum)
            phases[process] = phase == .sentZero ? Phase.fallbackZero : Phase.fallbackOne
        case .becomeByzantine:
            // With at most one fault, the published V1 branch requires faultyZeros' to be both 0 and 1.
            try #when(faultyCount < faultCount && phase != .byzantine && phase != .initialOne)
            phases[process] = .byzantine
            faultyCount += 1
            if phase == .initialZero {
                faultyZeros += 1
            }
        case .stutter:
            break
        }
    }

    // Faulty is the only branch that increments the fault count.
    @Fairness var progress: FairnessRule<Action> { .weak(.next, preserving: faultyCount) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        counts.contains(zerosSent) && counts.contains(onesSent) && counts.contains(faultyZeros) && counts.contains(faultyOnes)
            && (0...faultCount).contains(faultyCount)
            && Set(phases.keys) == processes && Set(zerosReceived.keys) == processes && Set(onesReceived.keys) == processes
            && zerosReceived.values.allSatisfy { counts.contains($0) }
            && onesReceived.values.allSatisfy { counts.contains($0) }
    }

    var zeroOnly: Bool {
        processes.allSatisfy { process in
            phases[process] != .fallbackZero && phases[process] != .fallbackOne && phases[process] != .decidedOne
        }
    }
    var oneOnly: Bool {
        processes.allSatisfy { process in
            phases[process] != .fallbackZero && phases[process] != .fallbackOne && phases[process] != .decidedZero
        }
    }

    @TLAName("OneStep0_Ltl") @Temporal var oneStepZero: TemporalProperty {
        .conditional(processes.allSatisfy { process in phases[process] == .initialZero },
            then: .always(zeroOnly), else: .always(true))
    }
    @TLAName("OneStep1_Ltl") @Temporal var oneStepOne: TemporalProperty {
        .conditional(processes.allSatisfy { process in phases[process] == .initialOne },
            then: .eventually(oneOnly), else: .always(true))
    }
}
