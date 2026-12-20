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

    @TLAName("vState") private(set) package var voucherStatus: TotalMap<Voucher, Status>
    @TLAName("vlcState") private(set) package var lifecyclePhase: TotalMap<Voucher, Phase>

    init(vouchers: Set<Voucher>) {
        self.vouchers = vouchers
        voucherStatus = TotalMap(keys: vouchers, repeating: Status.phantom)
        lifecyclePhase = TotalMap(keys: vouchers, repeating: Phase.initial)
    }

    @TLAName("Issue") @Action mutating func issue(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .phantom && lifecyclePhase[voucher] == .initial)
        voucherStatus[voucher] = .valid
        lifecyclePhase[voucher] = .working
    }

    @TLAName("Transfer") @Action mutating func transfer(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid)
    }

    @TLAName("Redeem") @Action mutating func redeem(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid && lifecyclePhase[voucher] == .working)
        voucherStatus[voucher] = .redeemed
        lifecyclePhase[voucher] = .done
    }

    @TLAName("Cancel") @Action mutating func cancel(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid && lifecyclePhase[voucher] == .working)
        voucherStatus[voucher] = .cancelled
        lifecyclePhase[voucher] = .done
    }

    @TLAName("VTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers
    }

    @TLAName("VConsistent") @Invariant var consistent: Bool {
        vouchers.allSatisfy { voucher in
            let status = voucherStatus[voucher]
            let phase = lifecyclePhase[voucher]
            return (phase == .initial && status == .phantom)
                || (phase == .working && status == .valid)
                || (phase == .done && (status == .redeemed || status == .cancelled))
        }
    }
}
