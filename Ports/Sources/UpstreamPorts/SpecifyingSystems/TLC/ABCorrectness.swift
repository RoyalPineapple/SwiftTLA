// A sender and receiver alternate a bit to distinguish a new message from a retransmission.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/TLC/ABCorrectness.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ABCorrectnessModel {
    package enum Datum: String, CaseIterable, FiniteTLAValueDomain {
        case d1, d2
        package static var defaultValue: Self { .d1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State {
        @TLAName("sBit") package var senderBit: Int
        @TLAName("sAck") package var acknowledgedBit: Int
        @TLAName("rBit") package var receiverBit: Int
        package var sent: Datum
        @TLAName("rcvd") package var receivedValue: Datum
    }

    package enum Action: Hashable, Sendable {
        @TLAName("CSndNewValue") case send(value: Datum)
        @TLAName("CRcvMsg") case receive
        @TLAName("CRcvAck") case acknowledge
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ABCorrectness") { (scope: SpecificationScope) in
            Extends(.naturals)
            let dataValues = scope.parameter(tlaName: "Data", as: Set<Datum>.self, in: Set<Set<Datum>>([Set<Datum>([Datum.d1, Datum.d2])]))
            let state = State.initially(in: scope,
                senderBit: .oneOf(IntRange(0, through: 1)),
                acknowledgedBit: .value(State.initial(\.senderBit)),
                receiverBit: .value(State.initial(\.senderBit)),
                sent: .oneOf(dataValues),
                receivedValue: .oneOf(dataValues))

            Do(Action.Label.send, over: dataValues) { value in
                Guard(state.acknowledgedBit == state.senderBit)
                state.sent.set(value)
                state.senderBit.set(1 - state.senderBit)
            }
            let receive = Do(Action.Label.receive, when: state.receiverBit != state.senderBit) {
                state.receiverBit.set(state.senderBit)
                state.receivedValue.set(state.sent)
            }
            let acknowledge = Do(Action.Label.acknowledge, when: state.receiverBit != state.acknowledgedBit) {
                state.acknowledgedBit.set(state.receiverBit)
            }
            WeakFairness(receive)
            WeakFairness(acknowledge)

            Invariant("TypeInv") {
                (0...1).contains(state.senderBit) && (0...1).contains(state.acknowledgedBit) && (0...1).contains(state.receiverBit)
                    && dataValues.contains(state.sent) && dataValues.contains(state.receivedValue)
            }
        }
    }
}

package enum ABCorrectnessChecks {
    package typealias Run = ABCorrectnessModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws { try .run("Upstream", configuration: .init(dataValues: [.d1, .d2]), checking: [.TypeInv]) }
    }
}
