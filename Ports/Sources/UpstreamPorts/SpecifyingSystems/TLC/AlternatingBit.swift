// A sender resends data until it receives an acknowledgment with the matching bit over a lossy
// channel.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/TLC/AlternatingBit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCAlternatingBit")
package struct AlternatingBitModel {
    package enum Datum: CaseIterable {
        case d1, d2
    }

    @TLAName("Data") package let dataValues: Set<Datum>
    @TLAName("msgQLen") package let messageQueueLimit: Int
    @TLAName("ackQLen") package let acknowledgementQueueLimit: Int

    @TLAName("msgQ") private(set) package var messageQueue: [Pair<Int, Datum>] = []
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
        senderBit = anyOf(0...1)
        acknowledgedBit = senderBit
        receiverBit = senderBit
        sent = anyOf(dataValues)
        receivedValue = anyOf(dataValues)
    }

    @Action("SndNewValue") mutating func send(@In(\Self.dataValues) value: Datum) throws {
        try require(acknowledgedBit == senderBit)
        let nextBit = 1 - senderBit
        messageQueue.append(Pair(first: nextBit, second: value))
        sent = value
        senderBit = nextBit
    }

    @Fair @Action("ReSndMsg") mutating func resend() throws {
        try require(acknowledgedBit != senderBit)
        messageQueue.append(Pair(first: senderBit, second: sent))
    }

    @Fair(.strong) @Action("RcvMsg") mutating func receive() throws {
        try require(!messageQueue.isEmpty)
        let message = messageQueue[0]
        receiverBit = message.first
        receivedValue = message.second
        messageQueue = Array(messageQueue.dropFirst())
    }

    @Fair @Action("SndAck") mutating func sendAck() {
        acknowledgementQueue.append(receiverBit)
    }

    @Fair(.strong) @Action("RcvAck") mutating func receiveAck() throws {
        try require(!acknowledgementQueue.isEmpty)
        acknowledgedBit = acknowledgementQueue[0]
        acknowledgementQueue = Array(acknowledgementQueue.dropFirst())
    }

    @Action("LoseMsg") mutating func loseMsg() throws {
        let index = try oneOf(0..<messageQueue.count)
        messageQueue.remove(at: index)
    }

    @Action("LoseAck") mutating func loseAck() throws {
        let index = try oneOf(0..<acknowledgementQueue.count)
        acknowledgementQueue.remove(at: index)
    }

    @Constraint var boundedQueues: Bool {
        messageQueue.count <= messageQueueLimit && acknowledgementQueue.count <= acknowledgementQueueLimit
    }

    var messages: Set<Pair<Int, Datum>> {
        Set(dataValues.flatMap { value in [Pair(first: 0, second: value), Pair(first: 1, second: value)] })
    }

    @Invariant("ABTypeInv") var typeInvariant: Bool {
        Array.all(of: messages).contains(messageQueue) && Array.all(of: [0, 1]).contains(acknowledgementQueue)
            && (0...1).contains(senderBit) && (0...1).contains(acknowledgedBit) && (0...1).contains(receiverBit)
            && dataValues.contains(sent) && dataValues.contains(receivedValue)
    }

    @Refinement("ABCSpec") var abstract: (configuration: ABCorrectnessModel.Configuration, state: ABCorrectnessModel.State) {
        (configuration: .init(dataValues: SwiftTLA.formalProjection(dataValues)),
         state: .init(senderBit: senderBit, acknowledgedBit: acknowledgedBit, receiverBit: receiverBit,
                      sent: SwiftTLA.formalProjection(sent), receivedValue: SwiftTLA.formalProjection(receivedValue)))
    }

    @Temporal("SentLeadsToRcvd") func sentLeadsToReceived(@In(\Self.dataValues) value: Datum) -> TemporalProperty {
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
