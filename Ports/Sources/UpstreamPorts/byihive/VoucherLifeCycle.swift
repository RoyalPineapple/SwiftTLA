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

    package struct Configuration {
        @TLAName("V") package let vouchers: FormalSet<Voucher>
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "VoucherLifeCycle") { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                voucherStatus: .value(FormalDictionary<Voucher, Status>.mapping(over: config.vouchers) { _ in Status.phantom }),
                lifecyclePhase: .value(FormalDictionary<Voucher, Phase>.mapping(over: config.vouchers) { _ in Phase.initial }))

            Do(Action.Label.issue, over: config.vouchers) { v in
                Guard(state.voucherStatus[v] == Status.phantom && state.lifecyclePhase[v] == Phase.initial)
                state.voucherStatus[v].set(Status.valid)
                state.lifecyclePhase[v].set(Phase.working)
            }
            Do(Action.Label.transfer, over: config.vouchers) { v in
                Guard(state.voucherStatus[v] == Status.valid)
                Skip()
            }
            Do(Action.Label.redeem, over: config.vouchers) { v in
                Guard(state.voucherStatus[v] == Status.valid && state.lifecyclePhase[v] == Phase.working)
                state.voucherStatus[v].set(Status.redeemed)
                state.lifecyclePhase[v].set(Phase.done)
            }
            Do(Action.Label.cancel, over: config.vouchers) { v in
                Guard(state.voucherStatus[v] == Status.valid && state.lifecyclePhase[v] == Phase.working)
                state.voucherStatus[v].set(Status.cancelled)
                state.lifecyclePhase[v].set(Phase.done)
            }

            Invariant("VTypeOK") {
                Functions(from: config.vouchers, to: SetExpr<Status>.literal(.phantom, .valid, .redeemed, .cancelled)).contains(state.voucherStatus)
                Functions(from: config.vouchers, to: SetExpr<Phase>.literal(.initial, .working, .done)).contains(state.lifecyclePhase)
            }
            Invariant("VConsistent") {
                config.vouchers.allSatisfy { v in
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

    package static let published = run("published", .init(vouchers: [.v1, .v2, .v3]))
    package static let oneVoucher = run("OneVoucher", .init(vouchers: [.v2]))
    package static let scenarios = [published, oneVoucher]

    private static func run(_ name: String, _ configuration: VoucherLifeCycleModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.VTypeOK, .VConsistent], deadlock: nil)
    }
}
