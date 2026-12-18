// Sending and receiving data use a handshake to keep successive transfers distinct.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/Composing/Channel.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "Channel")
package struct ChannelModel {
    package enum Datum: String, CaseIterable {
        case d1, d2, d3
        case ap1 = "d1_OF_DATUM", ap2 = "d2_OF_DATUM"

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

    @TLAName("Data") package let dataValues: Set<Datum>

    private(set) package var chan: Channel

    init(dataValues: Set<Datum>) {
        self.dataValues = dataValues
        chan = anyOf(Set(dataValues.flatMap { value in
            [Channel(ack: 0, rdy: 0, val: value), Channel(ack: 1, rdy: 1, val: value)]
        }))
    }

    @TLAName("Send") @Action mutating func send(@In(\Self.dataValues) d: Datum) throws {
        try require(chan.rdy == chan.ack)
        chan = Channel(ack: chan.ack, rdy: 1 - chan.rdy, val: d)
    }

    @TLAName("Rcv") @Action mutating func receive() throws {
        try require(chan.rdy != chan.ack)
        chan = Channel(ack: 1 - chan.ack, rdy: chan.rdy, val: chan.val)
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        dataValues.contains(chan.val) && (0...1).contains(chan.rdy) && (0...1).contains(chan.ack)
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
