// A bounded queue connects input and output channels and forwards values in arrival order.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/FIFO/InnerFIFOInstanced.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCInnerFIFO")
package struct BoundedFIFOModel {
    package enum Datum: String, CaseIterable {
        case m1, m2, m3
        case ap1 = "m1_OF_MSG", ap2 = "m2_OF_MSG", ap3 = "m3_OF_MSG"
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

    @TLAName("Message") package let messages: Set<Datum>
    package let constrainQueue: Bool
    @TLAName("qLen") package let queueLimit: Int

    @TLAName("in") private(set) package var input: Channel
    @TLAName("out") private(set) package var output: Channel
    @TLAName("q") private(set) package var queue: [Datum] = []

    init(messages: Set<Datum>, constrainQueue: Bool, queueLimit: Int) {
        self.messages = messages
        self.constrainQueue = constrainQueue
        self.queueLimit = queueLimit
        input = anyOf(Set(messages.flatMap { value in
            [Channel(val: value, rdy: 0, ack: 0), Channel(val: value, rdy: 1, ack: 1)]
        }))
        output = anyOf(Set(messages.flatMap { value in
            [Channel(val: value, rdy: 0, ack: 0), Channel(val: value, rdy: 1, ack: 1)]
        }))
    }

    // Equal bits leave the channel free. Flipping rdy offers a value, even if it equals the last one sent.
    @TLAName("SSend") @Action mutating func send(@In(\Self.messages) message: Datum) throws {
        try require(input.ack == input.rdy)
        input = Channel(val: message, rdy: 1 - input.rdy, ack: input.ack)
    }

    @TLAName("BufRcv") @Action mutating func enqueue() throws {
        try require(input.rdy != input.ack)
        input = Channel(val: input.val, rdy: input.rdy, ack: 1 - input.ack)
        queue.append(input.val)
    }

    // The head leaves the queue here. It stays on the output channel until the receiver acknowledges it.
    @TLAName("BufSend") @Action mutating func dequeue() throws {
        try require(!queue.isEmpty && output.rdy == output.ack)
        output = Channel(val: queue[0], rdy: 1 - output.rdy, ack: output.ack)
        queue = Array(queue.dropFirst())
    }

    @TLAName("RRcv") @Action mutating func receive() throws {
        try require(output.rdy != output.ack)
        output = Channel(val: output.val, rdy: output.rdy, ack: 1 - output.ack)
    }

    @Constraint var boundedQueue: Bool { !constrainQueue || queue.count <= queueLimit }

    var channelsAreValid: Bool {
        messages.contains(input.val) && (0...1).contains(input.rdy) && (0...1).contains(input.ack)
            && messages.contains(output.val) && (0...1).contains(output.rdy) && (0...1).contains(output.ack)
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool { channelsAreValid && Array.all(of: messages).contains(queue) }
    @TLAName("ChannelTypeInvariants") @Invariant var channelTypeInvariants: Bool { channelsAreValid && queue.count <= queueLimit }
}

package enum BoundedFIFOChecks {
    package typealias Run = BoundedFIFOModel.Machine.ValidationScenario

    package static let upstream = bounded("Upstream", messages: [.m1, .m2, .m3], queueLimit: 3)
    package static let oneMessage = bounded("OneMessage", messages: [.m1], queueLimit: 1)
    package static let apmcInnerFIFO = unbounded("APMCInnerFIFO", messages: [.ap1, .ap2, .ap3], queueLimit: 3)
    package static let oneAPMessage = unbounded("OneAPMessage", messages: [.ap1], queueLimit: 1)
    package static let scenarios = [upstream, apmcInnerFIFO, oneMessage, oneAPMessage]

    private static func bounded(_ name: String, messages: Set<BoundedFIFOModel.Datum>, queueLimit: Int) -> Run {
        .run(name, configuration: .init(messages: messages, constrainQueue: true, queueLimit: queueLimit),
             checking: [.TypeInvariant])
    }

    private static func unbounded(_ name: String, messages: Set<BoundedFIFOModel.Datum>, queueLimit: Int) -> Run {
        .run(name, configuration: .init(messages: messages, constrainQueue: false, queueLimit: queueLimit),
             checking: [], expectingViolations: [.ChannelTypeInvariants], checkingMode: .decisiveCounterexample)
    }
}
