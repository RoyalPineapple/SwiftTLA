// A request and its acknowledgment alternate across an asynchronous interface.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/AsynchronousInterface/AsynchInterface.tla

import SwiftTLA
import SwiftTLAMacros

/// The asynchronous handshake from *Specifying Systems*.
@TLAModel
package struct AsynchInterfaceModel {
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

    @TLAName("Data") package let dataValues: Set<Datum>

    @TLAName("val") private(set) package var value: Datum
    @TLAName("rdy") private(set) package var ready: Int
    @TLAName("ack") private(set) package var acknowledged: Int

    init(dataValues: Set<Datum>) {
        self.dataValues = dataValues
        value = anyOf(dataValues)
        ready = anyOf(0...1)
        acknowledged = ready
    }

    @TLAName("Send") @Action mutating func send() throws {
        try require(ready == acknowledged)
        let datum = try oneOf(dataValues)
        value = datum
        ready = 1 - ready
    }

    @TLAName("Rcv") @Action mutating func receive() throws {
        try require(ready != acknowledged)
        acknowledged = 1 - acknowledged
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        dataValues.contains(value) && (0...1).contains(ready) && (0...1).contains(acknowledged)
    }
}

package enum AsynchInterfaceChecks {
    package typealias Run = AsynchInterfaceModel.Machine.ValidationScenario

    private static func run(_ name: String, _ configuration: AsynchInterfaceModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeInvariant])
    }

    package static let upstream = run("Upstream", .init(dataValues: [.d1, .d2, .d3]))
    package static let apAsynchInterface = run("APAsynchInterface", .init(dataValues: [.ap1, .ap2]))
    package static let mixedData = run("MixedData", .init(dataValues: [.d1, .ap1]))
    package static let scenarios = [upstream, apAsynchInterface, mixedData]
}
