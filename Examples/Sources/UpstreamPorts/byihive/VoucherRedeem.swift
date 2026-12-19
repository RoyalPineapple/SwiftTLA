// A holder and a collector exchange messages to redeem a voucher.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byihive/VoucherRedeem.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("VoucherRedeem") @TLAModel
package struct VoucherRedeemModel {
    package enum Voucher: CaseIterable {
        case v1, v2, v3
    }
    package enum Participant: CaseIterable {
        case holder1, holder2, holder3, collector1, collector2, collector3
    }
    // Upstream messages are records with a `type` field. The two prepared messages share the
    // type "Prepared" upstream; here each kind of sender has its own tag so the cases stay distinct.
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("HolderPrepared") case holderPrepared(vh: Participant)
        @TLAName("CollectorPrepared") case collectorPrepared(vc: Participant)
        @TLAName("Redeem") case redeem
        @TLAName("Abort") case abort
    }
    package enum VoucherStatus: String, CaseIterable {
        case redeemed, valid
    }

    package enum LifecyclePhase: String, CaseIterable {
        case done, working
    }

    package enum ParticipantPhase: String, CaseIterable {
        case aborted, holding, prepared, redeemed, waiting
    }

    package enum ProviderPhase: String, CaseIterable {
        case initial = "init"
        case done
    }

    @TLAName("V") package let vouchers: Set<Voucher>
    @TLAName("H") package let holders: Set<Participant>
    @TLAName("C") package let collectors: Set<Participant>

    @TLAName("vState") private(set) package var voucherStatus: TotalMap<Voucher, VoucherStatus>
    @TLAName("vlcState") private(set) package var lifecyclePhase: TotalMap<Voucher, LifecyclePhase>
    @TLAName("hState") private(set) package var holderState: TotalMap<Participant, ParticipantPhase>
    @TLAName("cState") private(set) package var collectorState: TotalMap<Participant, ParticipantPhase>
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = .initial
    @TLAName("vtpRPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, holders: Set<Participant>, collectors: Set<Participant>) {
        self.vouchers = vouchers
        self.holders = holders
        self.collectors = collectors
        voucherStatus = TotalMap(keys: vouchers, repeating: VoucherStatus.valid)
        lifecyclePhase = TotalMap(keys: vouchers, repeating: LifecyclePhase.working)
        holderState = TotalMap(keys: holders, repeating: ParticipantPhase.holding)
        collectorState = TotalMap(keys: collectors, repeating: ParticipantPhase.waiting)
    }

    var participants: Set<Participant> { holders.union(collectors) }
    var redeemMessage: Message { Message.redeem }
    var abortMessage: Message { Message.abort }

    var allVouchersAreValid: Bool {
        Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in voucherStatus[voucher] == .valid }
    }
    var allLifecyclesAreWorking: Bool {
        Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in lifecyclePhase[voucher] == .working }
    }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.participants) holder: Participant,
        @In(\Self.participants) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(transactionProviderState == .initial)
        try #when(messages.contains(Message.holderPrepared(vh: holder)))
        try #when(messages.contains(Message.collectorPrepared(vc: collector)))
        preparedParticipants.insert(holder)
        preparedParticipants.insert(collector)
    }

    @TLAName("VTPRedeem") @Action mutating func providerRedeem(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid)
        try #when(lifecyclePhase[voucher] == .working)
        try #when(transactionProviderState == .initial)
        try #when(preparedParticipants == participants)
        transactionProviderState = .done
        voucherStatus[voucher] = .redeemed
        lifecyclePhase[voucher] = .done
        messages.insert(redeemMessage)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid)
        try #when(lifecyclePhase[voucher] == .working)
        try #when(transactionProviderState == .initial)
        transactionProviderState = .done
        messages.insert(abortMessage)
    }

    @TLAName("HPrepare") @Action mutating func holderPrepare(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(holderState[holder] == .holding)
        holderState[holder] = .prepared
        messages.insert(Message.holderPrepared(vh: holder))
    }

    @TLAName("HChooseToAbort") @Action mutating func holderChooseToAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(holderState[holder] == .holding)
        holderState[holder] = .aborted
    }

    @TLAName("HRcvRedeemMsg") @Action mutating func holderReceivesRedeem(@In(\Self.holders) holder: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers)
        try #when(Set(lifecyclePhase.keys) == vouchers)
        try #when(holderState[holder] == .holding)
        try #when(messages.contains(redeemMessage))
        holderState[holder] = .redeemed
    }

    @TLAName("HRcvAbortMsg") @Action mutating func holderReceivesAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(holderState[holder] == .holding)
        try #when(messages.contains(abortMessage))
        holderState[holder] = .aborted
    }

    @TLAName("CPrepare") @Action mutating func collectorPrepare(@In(\Self.collectors) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(collectorState[collector] == .waiting)
        collectorState[collector] = .prepared
        messages.insert(Message.collectorPrepared(vc: collector))
    }

    @TLAName("CChooseToAbort") @Action mutating func collectorChooseToAbort(@In(\Self.collectors) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(collectorState[collector] == .waiting)
        collectorState[collector] = .aborted
    }

    @TLAName("CRcvRedeemMsg") @Action mutating func collectorReceivesRedeem(@In(\Self.collectors) collector: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers)
        try #when(Set(lifecyclePhase.keys) == vouchers)
        try #when(collectorState[collector] == .waiting)
        try #when(messages.contains(redeemMessage))
        collectorState[collector] = .redeemed
    }

    @TLAName("CRcvAbortMsg") @Action mutating func collectorReceivesAbort(@In(\Self.collectors) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(collectorState[collector] == .waiting)
        try #when(messages.contains(abortMessage))
        collectorState[collector] = .aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers && Set(holderState.keys) == holders
            && Set(collectorState.keys) == collectors
            && holders.allSatisfy { holder in Set<ParticipantPhase>([.holding, .prepared, .redeemed, .aborted]).contains(holderState[holder]) }
            && collectors.allSatisfy { collector in
                Set<ParticipantPhase>([.waiting, .prepared, .redeemed, .aborted]).contains(collectorState[collector])
            }
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                message == redeemMessage || message == abortMessage
                    || holders.contains { holder in message == Message.holderPrepared(vh: holder) }
                    || collectors.contains { collector in message == Message.collectorPrepared(vc: collector) }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        holders.allSatisfy { h in
            collectors.allSatisfy { c in
                !(holderState[h] == .redeemed && collectorState[c] == .aborted)
                    && !(holderState[h] == .aborted && collectorState[c] == .redeemed)
            }
        }
    }
}

package enum VoucherRedeemChecks {
    package typealias Run = VoucherRedeemModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], collectors: [.collector1, .collector2, .collector3]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)

    package static let singleVoucher = Run.run("SingleVoucher",
        configuration: .init(vouchers: [.v1], holders: [.holder1], collectors: [.collector1]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)
}
