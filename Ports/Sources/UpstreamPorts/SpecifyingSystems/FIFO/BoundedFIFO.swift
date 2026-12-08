// A bounded queue connects input and output channels and forwards values in arrival order.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/FIFO/InnerFIFOInstanced.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BoundedFIFOModel {
    package enum Datum: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m1, m2, m3
        case ap1 = "m1_OF_MSG", ap2 = "m2_OF_MSG", ap3 = "m3_OF_MSG"
        package static var defaultValue: Self { .m1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue {
            switch self {
            case .m1, .m2, .m3: .constant(rawValue)
            case .ap1, .ap2, .ap3: .string(rawValue)
            }
        }
    }

    package struct Configuration {
        @TLAName("Message") package let messages: FormalSet<Datum>
        package let constrainQueue: Bool
        @TLAName("qLen") package let queueLimit: Int
    }

    package struct Channel: Hashable, Sendable {
        package let val: Datum
        package let rdy: Int
        package let ack: Int
    }

    package struct State {
        @TLAName("in") package var input: Channel
        @TLAName("out") package var output: Channel
        @TLAName("q") package var queue: [Datum] = Array<Datum>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("SSend") case send(message: Datum)
        @TLAName("BufRcv") case enqueue
        @TLAName("BufSend") case dequeue
        @TLAName("RRcv") case receive
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCInnerFIFO") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .sequences)
            let initialChannels = config.messages.flatMapping { value in
                Set<Int>([0, 1]).mapping { bit in
                    Channel.expression(val: value, rdy: bit, ack: bit)
                }
            }
            let state = State.initially(in: scope, input: .oneOf(initialChannels), output: .oneOf(initialChannels))

            // Equal bits mean the channel is free. Flipping rdy offers a value, even if it equals the last one sent.
            Do(Action.Label.send, over: config.messages) { message in
                Guard(state.input.ack == state.input.rdy)
                state.input.val.set(message)
                state.input.rdy.set(1 - state.input.rdy)
            }
            Do(Action.Label.enqueue, when: state.input.rdy != state.input.ack) {
                state.input.ack.set(1 - state.input.ack)
                state.queue.append(state.input.val)
            }
            // The head leaves the queue here. It stays on the output channel until the receiver acknowledges it.
            Do(Action.Label.dequeue, when: !state.queue.isEmpty && state.output.rdy == state.output.ack) {
                state.output.val.set(state.queue.head())
                state.output.rdy.set(1 - state.output.rdy)
                state.queue.set(state.queue.tail())
            }
            Do(Action.Label.receive, when: state.output.rdy != state.output.ack) {
                state.output.ack.set(1 - state.output.ack)
            }
            Constraint(!config.constrainQueue || state.queue.count <= config.queueLimit)
            let channelsAreValid = config.messages.contains(state.input.val) && (0...1).contains(state.input.rdy) && (0...1).contains(state.input.ack)
                && config.messages.contains(state.output.val) && (0...1).contains(state.output.rdy) && (0...1).contains(state.output.ack)
            Invariant("TypeInvariant") { channelsAreValid && Sequences(of: config.messages).contains(state.queue) }
            Invariant("ChannelTypeInvariants") { channelsAreValid && state.queue.count <= config.queueLimit }
        }
    }
}

package enum BoundedFIFOChecks {
    package typealias Run = BoundedFIFOModel.Machine.ValidationScenario

    package static let upstream = bounded("Upstream", messages: [.m1, .m2, .m3], queueLimit: 3)
    package static let oneMessage = bounded("OneMessage", messages: [.m1], queueLimit: 1)
    package static let apmcInnerFIFO = unbounded("APMCInnerFIFO", messages: [.ap1, .ap2, .ap3], queueLimit: 3)
    package static let oneAPMessage = unbounded("OneAPMessage", messages: [.ap1], queueLimit: 1)
    package static let scenarios = [upstream, apmcInnerFIFO, oneMessage, oneAPMessage]

    private static func bounded(_ name: String, messages: FormalSet<BoundedFIFOModel.Datum>, queueLimit: Int) -> Run {
        .run(name, configuration: .init(messages: messages, constrainQueue: true, queueLimit: queueLimit),
             checking: [.TypeInvariant])
    }

    private static func unbounded(_ name: String, messages: FormalSet<BoundedFIFOModel.Datum>, queueLimit: Int) -> Run {
        .run(name, configuration: .init(messages: messages, constrainQueue: false, queueLimit: queueLimit),
             checking: [], expectingViolations: [.ChannelTypeInvariants], checkingMode: .decisiveCounterexample)
    }
}
