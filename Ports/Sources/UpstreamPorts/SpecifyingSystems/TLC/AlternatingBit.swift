// A sender resends data until it receives an acknowledgment with the matching bit over a lossy
// channel.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/TLC/AlternatingBit.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum AlternatingBitModel {
    package enum Datum: String, CaseIterable, FiniteTLAValueDomain {
        case d1, d2
        package static var defaultValue: Self { .d1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State {
        @TLAName("msgQ") package var messageQueue: [Pair<Int, Datum>]
        @TLAName("ackQ") package var acknowledgementQueue: [Int] = [Int]()
        @TLAName("sBit") package var senderBit: Int
        @TLAName("sAck") package var acknowledgedBit: Int
        @TLAName("rBit") package var receiverBit: Int
        package var sent: Datum
        @TLAName("rcvd") package var receivedValue: Datum
    }

    package enum Action: Hashable, Sendable {
        @TLAName("SndNewValue") case send(value: Datum)
        @TLAName("ReSndMsg") case resend
        @TLAName("RcvMsg") case receive
        @TLAName("SndAck") case sendAck
        @TLAName("RcvAck") case receiveAck
        @TLAName("LoseMsg") case loseMsg
        @TLAName("LoseAck") case loseAck
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "MCAlternatingBit") { (scope: SpecificationScope) in
            Extends(.naturals, .sequences)
            let dataValues = scope.parameter(tlaName: "Data", as: Set<Datum>.self, in: Set<Set<Datum>>([Set<Datum>([Datum.d1, Datum.d2])]))
            let messageQueueLimit = scope.parameter(tlaName: "msgQLen", as: Int.self, in: 2...2)
            let acknowledgementQueueLimit = scope.parameter(tlaName: "ackQLen", as: Int.self, in: 2...2)
            let state = State.initially(in: scope,
                messageQueue: .value([Pair<Int, Datum>]()),
                senderBit: .oneOf(IntRange(0, through: 1)),
                acknowledgedBit: .value(State.initial(\.senderBit)),
                receiverBit: .value(State.initial(\.senderBit)),
                sent: .oneOf(dataValues),
                receivedValue: .oneOf(dataValues))

            Do(Action.Label.send, over: dataValues) { value in
                Guard(state.acknowledgedBit == state.senderBit)
                state.messageQueue.append(Pair<Int, Datum>.literal(1 - state.senderBit, value))
                state.sent.set(value)
                state.senderBit.set(1 - state.senderBit)
            }
            let resend = Do(Action.Label.resend, when: state.acknowledgedBit != state.senderBit) {
                state.messageQueue.append(Pair<Int, Datum>.literal(state.senderBit, state.sent))
            }
            let receive = Do(Action.Label.receive, when: !state.messageQueue.isEmpty) {
                state.receiverBit.set(state.messageQueue.head().first())
                state.receivedValue.set(state.messageQueue.head().second())
                state.messageQueue.set(state.messageQueue.tail())
            }
            let sendAck = Do(Action.Label.sendAck) { state.acknowledgementQueue.append(state.receiverBit) }
            let receiveAck = Do(Action.Label.receiveAck, when: !state.acknowledgementQueue.isEmpty) {
                state.acknowledgedBit.set(state.acknowledgementQueue.head())
                state.acknowledgementQueue.set(state.acknowledgementQueue.tail())
            }
            Do(Action.Label.loseMsg) {
                With(IntRange(1, through: state.messageQueue.count)) { i in state.messageQueue.set(state.messageQueue.removing(at: i)) }
            }
            Do(Action.Label.loseAck) {
                With(IntRange(1, through: state.acknowledgementQueue.count)) { i in state.acknowledgementQueue.set(state.acknowledgementQueue.removing(at: i)) }
            }
            WeakFairness(resend)
            WeakFairness(sendAck)
            StrongFairness(receive)
            StrongFairness(receiveAck)
            Constraint(state.messageQueue.count <= messageQueueLimit && state.acknowledgementQueue.count <= acknowledgementQueueLimit)
            let messages = Set<Int>([0, 1]).flatMapping { bit in
                dataValues.mapping { value in Pair<Int, Datum>.literal(bit, value) }
            }
            Invariant("ABTypeInv") {
                Sequences(of: messages).contains(state.messageQueue) && Sequences(of: Set<Int>([0, 1])).contains(state.acknowledgementQueue)
                (0...1).contains(state.senderBit) && (0...1).contains(state.acknowledgedBit) && (0...1).contains(state.receiverBit)
                dataValues.contains(state.sent) && dataValues.contains(state.receivedValue)
            }
            let abstraction = Instance(of: ABCorrectnessModel.Machine.self) { Bind(\.dataValues, projecting: dataValues) }
            Refinement("ABCSpec", instance: abstraction) {
                Map(\.senderBit, projecting: state.senderBit)
                Map(\.acknowledgedBit, projecting: state.acknowledgedBit)
                Map(\.receiverBit, projecting: state.receiverBit)
                Map(\.sent, projecting: state.sent)
                Map(\.receivedValue, projecting: state.receivedValue)
            }
            Temporal("SentLeadsToRcvd", forEach: dataValues) { d in
                .leadsTo(state.sent == d && state.senderBit != state.acknowledgedBit, state.receivedValue == d)
            }
        }
    }
}

package enum AlternatingBitChecks {
    package typealias Run = AlternatingBitModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(dataValues: [.d1, .d2], messageQueueLimit: 2, acknowledgementQueueLimit: 2),
                     checking: [.ABTypeInv, .SentLeadsToRcvd, .ABCSpec])
        }
    }
}
