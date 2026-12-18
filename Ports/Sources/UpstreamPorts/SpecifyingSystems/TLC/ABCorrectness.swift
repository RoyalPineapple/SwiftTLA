// A sender and receiver alternate a bit to distinguish a new message from a retransmission.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/TLC/ABCorrectness.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ABCorrectnessModel {
    package enum Datum: CaseIterable {
        case d1, d2
    }

    @TLAName("Data") package let dataValues: Set<Datum>

    @TLAName("sBit") private(set) package var senderBit: Int
    @TLAName("sAck") private(set) package var acknowledgedBit: Int
    @TLAName("rBit") private(set) package var receiverBit: Int
    private(set) package var sent: Datum
    @TLAName("rcvd") private(set) package var receivedValue: Datum

    init(dataValues: Set<Datum>) {
        self.dataValues = dataValues
        senderBit = anyOf(0...1)
        acknowledgedBit = senderBit
        receiverBit = senderBit
        sent = anyOf(dataValues)
        receivedValue = anyOf(dataValues)
    }

    @TLAName("CSndNewValue") @Action mutating func send(value: Datum) throws {
        try require(dataValues.contains(value))
        try require(acknowledgedBit == senderBit)
        sent = value
        senderBit = 1 - senderBit
    }

    @Fair @TLAName("CRcvMsg") @Action mutating func receive() throws {
        try require(receiverBit != senderBit)
        receiverBit = senderBit
        receivedValue = sent
    }

    @Fair @TLAName("CRcvAck") @Action mutating func acknowledge() throws {
        try require(receiverBit != acknowledgedBit)
        acknowledgedBit = receiverBit
    }

    @TLAName("TypeInv") @Invariant var typeInvariant: Bool {
        (0...1).contains(senderBit) && (0...1).contains(acknowledgedBit) && (0...1).contains(receiverBit)
            && dataValues.contains(sent) && dataValues.contains(receivedValue)
    }
}

package enum ABCorrectnessChecks {
    package typealias Run = ABCorrectnessModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream", configuration: .init(dataValues: [.d1, .d2]), checking: [.TypeInv])
    package static let singleValue = Run.run("SingleValue", configuration: .init(dataValues: [.d2]), checking: [.TypeInv])
}
