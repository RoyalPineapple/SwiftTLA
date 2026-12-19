// A sender resends data until it receives an acknowledgment with the matching bit over a lossy
// channel.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/TLC/AlternatingBit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCAlternatingBit") @TLAModel
package struct AlternatingBitModel {
    package enum Datum: CaseIterable {
        case d1, d2
    }

    /// A data message: the alternating bit and the value it carries.
    package struct Message: Hashable, Sendable {
        package let bit: Int
        package let value: Datum
    }

    @TLAName("Data") package let dataValues: Set<Datum>
    @TLAName("msgQLen") package let messageQueueLimit: Int
    @TLAName("ackQLen") package let acknowledgementQueueLimit: Int

    @TLAName("msgQ") private(set) package var messageQueue: [Message] = []
    @TLAName("ackQ") private(set) package var acknowledgementQueue: [Int] = []
    @TLAName("sBit") private(set) package var senderBit: Int
    @TLAName("sAck") private(set) package var acknowledgedBit: Int
    @TLAName("rBit") private(set) package var receiverBit: Int
    private(set) package var sent: Datum
    @TLAName("rcvd") private(set) package var receivedValue: Datum

    init(dataValues: Set<Datum>, messageQueueLimit: Int, acknowledgementQueueLimit: Int) {
        self.dataValues = dataValues
        self.messageQueueLimit = messageQueueLimit
        self.acknowledgementQueueLimit = acknowledgementQueueLimit
        senderBit = #anyOf(0...1)
        acknowledgedBit = senderBit
        receiverBit = senderBit
        sent = #anyOf(dataValues)
        receivedValue = #anyOf(dataValues)
    }

    @TLAName("SndNewValue") @Action mutating func send(@In(\Self.dataValues) value: Datum) throws {
        try #when(acknowledgedBit == senderBit)
        let nextBit = 1 - senderBit
        messageQueue.append(Message(bit: nextBit, value: value))
        sent = value
        senderBit = nextBit
    }

    @Fair @TLAName("ReSndMsg") @Action mutating func resend() throws {
        try #when(acknowledgedBit != senderBit)
        messageQueue.append(Message(bit: senderBit, value: sent))
    }

    @Fair(.strong) @TLAName("RcvMsg") @Action mutating func receive() throws {
        try #when(!messageQueue.isEmpty)
        let message = messageQueue[0]
        receiverBit = message.bit
        receivedValue = message.value
        messageQueue.remove(at: 0)
    }

    @Fair @TLAName("SndAck") @Action mutating func sendAck() {
        acknowledgementQueue.append(receiverBit)
    }

    @Fair(.strong) @TLAName("RcvAck") @Action mutating func receiveAck() throws {
        try #when(!acknowledgementQueue.isEmpty)
        acknowledgedBit = acknowledgementQueue[0]
        acknowledgementQueue.remove(at: 0)
    }

    @TLAName("LoseMsg") @Action mutating func loseMsg() throws {
        let index = try #oneOf(0..<messageQueue.count)
        messageQueue.remove(at: index)
    }

    @TLAName("LoseAck") @Action mutating func loseAck() throws {
        let index = try #oneOf(0..<acknowledgementQueue.count)
        acknowledgementQueue.remove(at: index)
    }

    @Constraint var boundedQueues: Bool {
        messageQueue.count <= messageQueueLimit && acknowledgementQueue.count <= acknowledgementQueueLimit
    }

    var messages: Set<Message> {
        Set(dataValues.flatMap { value in [Message(bit: 0, value: value), Message(bit: 1, value: value)] })
    }

    @TLAName("ABTypeInv") @Invariant var typeInvariant: Bool {
        Array.all(of: messages).contains(messageQueue) && Array.all(of: [0, 1]).contains(acknowledgementQueue)
            && (0...1).contains(senderBit) && (0...1).contains(acknowledgedBit) && (0...1).contains(receiverBit)
            && dataValues.contains(sent) && dataValues.contains(receivedValue)
    }

    @TLAName("ABCSpec") @Refinement var abstract: (configuration: ABCorrectnessModel.Configuration, state: ABCorrectnessModel.State) {
        (configuration: .init(dataValues: SwiftTLA.formalProjection(dataValues)),
         state: .init(senderBit: senderBit, acknowledgedBit: acknowledgedBit, receiverBit: receiverBit,
                      sent: SwiftTLA.formalProjection(sent), receivedValue: SwiftTLA.formalProjection(receivedValue)))
    }

    @TLAName("SentLeadsToRcvd") @Temporal func sentLeadsToReceived(@In(\Self.dataValues) value: Datum) -> TemporalProperty {
        .leadsTo(sent == value && senderBit != acknowledgedBit, receivedValue == value)
    }
}

package enum AlternatingBitChecks {
    package typealias Run = AlternatingBitModel.Machine.ValidationScenario

    package static let upstream = run("Upstream", .init(dataValues: [.d1, .d2], messageQueueLimit: 2, acknowledgementQueueLimit: 2))
    package static let singleValue = run("SingleValue", .init(dataValues: [.d2], messageQueueLimit: 1, acknowledgementQueueLimit: 1))

    private static func run(_ name: String, _ configuration: AlternatingBitModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.ABTypeInv, .SentLeadsToRcvd, .ABCSpec])
    }
}
