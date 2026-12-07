// Sending and receiving data use a handshake to keep successive transfers distinct.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/Composing/Channel.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ChannelModel {
    package enum Datum: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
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

    package struct Configuration {
        @TLAName("Data") package let dataValues: FormalSet<Datum>
    }

    package struct State {
        package var chan: Channel
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Send") case send(d: Datum)
        @TLAName("Rcv") case receive
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Channel") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            let state = State.initially(in: scope, chan: .oneOf(config.dataValues.flatMapping { value in
                Set<Int>([0, 1]).mapping { bit in
                    Channel.expression(ack: bit, rdy: bit, val: value)
                }
            }))

            Do(Action.Label.send, over: config.dataValues) { d in
                Guard(state.chan.rdy == state.chan.ack)
                state.chan.val.set(d)
                state.chan.rdy.set(1 - state.chan.rdy)
            }
            Do(Action.Label.receive, when: state.chan.rdy != state.chan.ack) {
                state.chan.ack.set(1 - state.chan.ack)
            }
            Invariant("TypeInvariant") {
                config.dataValues.contains(state.chan.val)
                    && (0...1).contains(state.chan.rdy)
                    && (0...1).contains(state.chan.ack)
            }
        }
    }
}

package enum ChannelChecks {
    package typealias Run = ChannelModel.Machine.ValidationScenario

    private static func run(_ name: String, _ configuration: ChannelModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeInvariant])
    }

    package static let upstream = run("Upstream", .init(dataValues: [.d1, .d2, .d3]))
    package static let apChannel = run("APChannel", .init(dataValues: [.ap1, .ap2]))
    package static let mixedData = run("MixedData", .init(dataValues: [.d1, .ap1]))
    package static let scenarios = [upstream, apChannel, mixedData]
}
