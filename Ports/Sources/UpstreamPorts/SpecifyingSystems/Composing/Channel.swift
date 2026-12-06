// Sending and receiving data use a handshake to keep successive transfers distinct.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/Composing/Channel.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ChannelModel {
    package enum Datum: String, CaseIterable, FiniteTLAValueDomain {
        case d1, d2, d3
        case ap1 = "d1_OF_DATUM", ap2 = "d2_OF_DATUM"

        package static var defaultValue: Self { .d1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue {
            switch self {
            case .d1, .d2, .d3: .constant(rawValue)
            case .ap1, .ap2: .string(rawValue)
            }
        }
    }

    package struct Channel: Hashable, Sendable {
        package let ack: Int
        package let rdy: Int
        package let val: Datum
    }

    package struct State {
        package var chan: Channel
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Send") case send(d: Datum)
        @TLAName("Rcv") case receive
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Channel") { (scope: SpecificationScope) in
            Extends(.naturals)
            let Data = scope.parameter(as: Set<Datum>.self, in: Set<Set<Datum>>([
                Set<Datum>([Datum.d1, Datum.d2, Datum.d3]), Set<Datum>([Datum.ap1, Datum.ap2])
            ]))
            let state = State.initially(in: scope, chan: .oneOf(Data.flatMapping { value in
                Set<Int>([0, 1]).mapping { bit in
                    Channel.expression(ack: bit, rdy: bit, val: value)
                }
            }))

            Do(Action.Label.send, over: Data) { d in
                Guard(state.chan.rdy == state.chan.ack)
                state.chan.val.set(d)
                state.chan.rdy.set(1 - state.chan.rdy)
            }
            Do(Action.Label.receive, when: state.chan.rdy != state.chan.ack) {
                state.chan.ack.set(1 - state.chan.ack)
            }
            Invariant("TypeInvariant") {
                Data.contains(state.chan.val)
                    && (0...1).contains(state.chan.rdy)
                    && (0...1).contains(state.chan.ack)
            }
        }
    }
}

package enum ChannelChecks {
    package typealias Run = ChannelModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws { try .run("Upstream", configuration: .init(Data: [.d1, .d2, .d3]), checking: [.TypeInvariant]) }
    }

    package static var apChannel: Run {
        get throws { try .run("APChannel", configuration: .init(Data: [.ap1, .ap2]), checking: [.TypeInvariant]) }
    }

    package static var scenarios: [Run] { get throws { try [upstream, apChannel] } }
}
