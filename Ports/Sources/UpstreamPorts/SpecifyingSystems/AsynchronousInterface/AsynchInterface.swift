// A request and its acknowledgment alternate across an asynchronous interface.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/AsynchronousInterface/AsynchInterface.tla

import SwiftTLA
import SwiftTLAMacros

/// The asynchronous handshake from *Specifying Systems*.
@TLAModel
package enum AsynchInterfaceModel {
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

    package struct Configuration {
        @TLAName("Data") package let dataValues: FormalSet<Datum>
    }

    package struct State {
        @TLAName("val") package var value: Datum
        @TLAName("rdy") package var ready: Int
        @TLAName("ack") package var acknowledged: Int
    }

    package enum Action: String, CaseIterable, Sendable {
        case send = "Send"
        case receive = "Rcv"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "AsynchInterface") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            let state = State.initially(in: scope,
                value: .oneOf(config.dataValues),
                ready: .oneOf(IntRange(0, through: 1)),
                acknowledged: .value(State.initial(\.ready)))

            Do(Action.send, when: state.ready == state.acknowledged) {
                With(config.dataValues) { datum in
                    state.value.set(datum)
                }
                state.ready.set(1 - state.ready)
            }
            Do(Action.receive, when: state.ready != state.acknowledged) {
                state.acknowledged.set(1 - state.acknowledged)
            }
            Invariant("TypeInvariant") {
                config.dataValues.contains(state.value) && (0...1).contains(state.ready) && (0...1).contains(state.acknowledged)
            }
        }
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
