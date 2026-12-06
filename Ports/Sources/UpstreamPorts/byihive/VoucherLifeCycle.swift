// A voucher can be issued, transferred, redeemed, or canceled.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byihive/VoucherLifeCycle.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum VoucherLifeCycleModel {
    package enum Voucher: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case v1, v2, v3
        package static var defaultValue: Self { .v1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Status: String, CaseIterable, FormalCollectionElement { case phantom, valid, redeemed, cancelled }
    package enum Phase: String, CaseIterable, FormalCollectionElement { case initial = "init", working, done }
    package struct State {
        @TLAName("vState") package var voucherStatus: FormalDictionary<Voucher, Status>
        @TLAName("vlcState") package var lifecyclePhase: FormalDictionary<Voucher, Phase>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Issue") case issue(v: Voucher)
        @TLAName("Transfer") case transfer(v: Voucher)
        @TLAName("Redeem") case redeem(v: Voucher)
        @TLAName("Cancel") case cancel(v: Voucher)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "VoucherLifeCycle") { (scope: SpecificationScope) in
            let vouchers = scope.parameter(tlaName: "V", as: Set<Voucher>.self, in: Subsets(of: Voucher.all.assuming(Set<Voucher>.self)))
            let state = State.initially(in: scope,
                voucherStatus: .value(FormalDictionary<Voucher, Status>.mapping(over: vouchers) { _ in Status.phantom }),
                lifecyclePhase: .value(FormalDictionary<Voucher, Phase>.mapping(over: vouchers) { _ in Phase.initial }))

            Do(Action.Label.issue, over: vouchers) { v in
                Guard(state.voucherStatus[v] == Status.phantom && state.lifecyclePhase[v] == Phase.initial)
                state.voucherStatus[v].set(Status.valid)
                state.lifecyclePhase[v].set(Phase.working)
            }
            Do(Action.Label.transfer, over: vouchers) { v in
                Guard(state.voucherStatus[v] == Status.valid)
                Skip()
            }
            Do(Action.Label.redeem, over: vouchers) { v in
                Guard(state.voucherStatus[v] == Status.valid && state.lifecyclePhase[v] == Phase.working)
                state.voucherStatus[v].set(Status.redeemed)
                state.lifecyclePhase[v].set(Phase.done)
            }
            Do(Action.Label.cancel, over: vouchers) { v in
                Guard(state.voucherStatus[v] == Status.valid && state.lifecyclePhase[v] == Phase.working)
                state.voucherStatus[v].set(Status.cancelled)
                state.lifecyclePhase[v].set(Phase.done)
            }

            Invariant("VTypeOK") {
                Functions(from: vouchers, to: SetExpr<Status>.literal(.phantom, .valid, .redeemed, .cancelled)).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<Phase>.literal(.initial, .working, .done)).contains(state.lifecyclePhase)
            }
            Invariant("VConsistent") {
                vouchers.allSatisfy { v in
                    (state.lifecyclePhase[v] == Phase.done && (state.voucherStatus[v] == Status.redeemed || state.voucherStatus[v] == Status.cancelled))
                        || (state.lifecyclePhase[v] == Phase.initial && state.voucherStatus[v] == Status.phantom)
                        || (state.lifecyclePhase[v] == Phase.working && state.voucherStatus[v] == Status.valid)
                }
            }
        }
    }
}

package enum VoucherLifeCycleChecks {
    package typealias Run = VoucherLifeCycleModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(vouchers: [.v1, .v2, .v3]),
                     checking: [.VTypeOK, .VConsistent],
                     deadlock: nil)
        }
    }
}
