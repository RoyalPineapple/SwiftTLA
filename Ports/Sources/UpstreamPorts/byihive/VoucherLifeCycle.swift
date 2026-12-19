// A voucher can be issued, transferred, redeemed, or canceled.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byihive/VoucherLifeCycle.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct VoucherLifeCycleModel {
    package enum Voucher: CaseIterable {
        case v1, v2, v3
    }

    package enum Status: String, CaseIterable { case phantom, valid, redeemed, cancelled }
    package enum Phase: String, CaseIterable { case initial = "init", working, done }
    @TLAName("V") package let vouchers: Set<Voucher>

    @TLAName("vState") private(set) package var voucherStatus: [Voucher: Status]
    @TLAName("vlcState") private(set) package var lifecyclePhase: [Voucher: Phase]

    init(vouchers: Set<Voucher>) {
        self.vouchers = vouchers
        voucherStatus = Dictionary(uniqueKeysWithValues: vouchers.map { v in (v, Status.phantom) })
        lifecyclePhase = Dictionary(uniqueKeysWithValues: vouchers.map { v in (v, Phase.initial) })
    }

    @TLAName("Issue") @Action mutating func issue(v: Voucher) throws {
        try #when(vouchers.contains(v))
        try #when(voucherStatus[v]! == .phantom && lifecyclePhase[v]! == .initial)
        voucherStatus[v] = .valid
        lifecyclePhase[v] = .working
    }

    @TLAName("Transfer") @Action mutating func transfer(v: Voucher) throws {
        try #when(vouchers.contains(v))
        try #when(voucherStatus[v]! == .valid)
    }

    @TLAName("Redeem") @Action mutating func redeem(v: Voucher) throws {
        try #when(vouchers.contains(v))
        try #when(voucherStatus[v]! == .valid && lifecyclePhase[v]! == .working)
        voucherStatus[v] = .redeemed
        lifecyclePhase[v] = .done
    }

    @TLAName("Cancel") @Action mutating func cancel(v: Voucher) throws {
        try #when(vouchers.contains(v))
        try #when(voucherStatus[v]! == .valid && lifecyclePhase[v]! == .working)
        voucherStatus[v] = .cancelled
        lifecyclePhase[v] = .done
    }

    @TLAName("VTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers
            && vouchers.allSatisfy { voucher in
                Set<Status>([.phantom, .valid, .redeemed, .cancelled]).contains(voucherStatus[voucher]!)
                    && Set<Phase>([.initial, .working, .done]).contains(lifecyclePhase[voucher]!)
            }
    }

    @TLAName("VConsistent") @Invariant var consistent: Bool {
        vouchers.allSatisfy { v in
            (lifecyclePhase[v]! == .done && (voucherStatus[v]! == .redeemed || voucherStatus[v]! == .cancelled))
                || (lifecyclePhase[v]! == .initial && voucherStatus[v]! == .phantom)
                || (lifecyclePhase[v]! == .working && voucherStatus[v]! == .valid)
        }
    }
}

package enum VoucherLifeCycleChecks {
    package typealias Run = VoucherLifeCycleModel.Machine.ValidationScenario

    package static let published = run("published", .init(vouchers: [.v1, .v2, .v3]))
    package static let oneVoucher = run("OneVoucher", .init(vouchers: [.v2]))
    package static let scenarios = [published, oneVoucher]

    private static func run(_ name: String, _ configuration: VoucherLifeCycleModel.Machine.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.VTypeOK, .VConsistent], deadlock: nil)
    }
}
