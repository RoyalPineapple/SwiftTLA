// A bounded queue connects input and output channels and forwards values in arrival order.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/FIFO/InnerFIFOInstanced.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BoundedFIFOModel {
    package enum Datum: String, CaseIterable, FiniteTLAValueDomain {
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
        #spec(State.self, actions: Action.self, named: "MCInnerFIFO") { (scope: SpecificationScope) in
            Extends(.naturals, .sequences)
            let Message = scope.parameter(as: Set<Datum>.self, in: Set<Set<Datum>>([
                Set<Datum>([Datum.m1, Datum.m2, Datum.m3]), Set<Datum>([Datum.ap1, Datum.ap2, Datum.ap3])
            ]))
            let constrainQueue = scope.parameter(as: Bool.self)
            let qLen = scope.parameter(as: Int.self, in: 3...3)
            let initialChannels = Message.flatMapping { value in
                Set<Int>([0, 1]).mapping { bit in
                    Channel.expression(val: value, rdy: bit, ack: bit)
                }
            }
            let state = State.initially(in: scope, input: .oneOf(initialChannels), output: .oneOf(initialChannels))

            // Equal bits mean the channel is free. Flipping rdy offers a value, even if it equals the last one sent.
            Do(Action.Label.send, over: Message) { message in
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
            Constraint(!constrainQueue || state.queue.count <= qLen)
            let channelsAreValid = Message.contains(state.input.val) && (0...1).contains(state.input.rdy) && (0...1).contains(state.input.ack)
                && Message.contains(state.output.val) && (0...1).contains(state.output.rdy) && (0...1).contains(state.output.ack)
            Invariant("TypeInvariant") { channelsAreValid && Sequences(of: Message).contains(state.queue) }
            Invariant("ChannelTypeInvariants") { channelsAreValid && state.queue.count <= qLen }
        }
    }
}

package enum BoundedFIFOChecks {
    package typealias Run = BoundedFIFOModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(Message: [.m1, .m2, .m3], constrainQueue: true, qLen: 3),
                     checking: [.TypeInvariant])
        }
    }

    package static var apmcInnerFIFO: Run {
        get throws {
            try .run("APMCInnerFIFO",
                     configuration: .init(Message: [.ap1, .ap2, .ap3], constrainQueue: false, qLen: 3),
                     checking: [],
                     expectingViolations: [.ChannelTypeInvariants],
                     checkingMode: .decisiveCounterexample)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, apmcInnerFIFO] } }
}
