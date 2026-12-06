// A request and its acknowledgment alternate across an asynchronous interface.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/AsynchronousInterface/AsynchInterface.tla

import SwiftTLA
import SwiftTLAMacros

/// The asynchronous handshake from *Specifying Systems*.
@TLAModel
package enum AsynchInterfaceModel {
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
        #spec(State.self, actions: Action.self, named: "AsynchInterface") { (scope: SpecificationScope) in
            Extends(.naturals)
            let Data = scope.parameter(as: Set<Datum>.self, in: Set<Set<Datum>>([
                Set<Datum>([Datum.d1, Datum.d2, Datum.d3]), Set<Datum>([Datum.ap1, Datum.ap2])
            ]))
            let state = State.initially(in: scope,
                value: .oneOf(Data),
                ready: .oneOf(IntRange(0, through: 1)),
                acknowledged: .value(State.initial(\.ready)))

            Do(Action.send, when: state.ready == state.acknowledged) {
                With(Data) { datum in
                    state.value.set(datum)
                }
                state.ready.set(1 - state.ready)
            }
            Do(Action.receive, when: state.ready != state.acknowledged) {
                state.acknowledged.set(1 - state.acknowledged)
            }
            Invariant("TypeInvariant") {
                Data.contains(state.value) && (0...1).contains(state.ready) && (0...1).contains(state.acknowledged)
            }
        }
    }
}

package enum AsynchInterfaceChecks {
    package typealias Run = AsynchInterfaceModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws { try .run("Upstream", configuration: .init(Data: [.d1, .d2, .d3]), checking: [.TypeInvariant]) }
    }

    package static var apAsynchInterface: Run {
        get throws { try .run("APAsynchInterface", configuration: .init(Data: [.ap1, .ap2]), checking: [.TypeInvariant]) }
    }

    package static var scenarios: [Run] { get throws { try [upstream, apAsynchInterface] } }
}
