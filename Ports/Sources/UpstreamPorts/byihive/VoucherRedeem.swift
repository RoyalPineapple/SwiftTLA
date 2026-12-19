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
    package enum MessageKind: String, CaseIterable, Sendable {
        case abort = "Abort"
        case prepared = "Prepared"
        case redeem = "Redeem"
    }

    package struct HolderPrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vh: Participant
    }
    package struct CollectorPrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vc: Participant
    }
    package struct Broadcast: Hashable, Sendable { package let type: MessageKind }
    package typealias OtherMessage = OneOf<CollectorPrepared, Broadcast>
    package typealias Message = OneOf<HolderPrepared, OtherMessage>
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

    @TLAName("vState") private(set) package var voucherStatus: [Voucher: VoucherStatus]
    @TLAName("vlcState") private(set) package var lifecyclePhase: [Voucher: LifecyclePhase]
    @TLAName("hState") private(set) package var holderState: [Participant: ParticipantPhase]
    @TLAName("cState") private(set) package var collectorState: [Participant: ParticipantPhase]
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = ProviderPhase.initial
    @TLAName("vtpRPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, holders: Set<Participant>, collectors: Set<Participant>) {
        self.vouchers = vouchers
        self.holders = holders
        self.collectors = collectors
        voucherStatus = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, VoucherStatus.valid)
        })
        lifecyclePhase = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, LifecyclePhase.working)
        })
        holderState = Dictionary(uniqueKeysWithValues: holders.map { member in
            (member, ParticipantPhase.holding)
        })
        collectorState = Dictionary(uniqueKeysWithValues: collectors.map { member in
            (member, ParticipantPhase.waiting)
        })
    }

    var participants: Set<Participant> { holders.union(collectors) }
    var redeemMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.redeem))) }
    var abortMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort))) }

    var allVouchersAreValid: Bool {
        Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in Set<VoucherStatus>([.valid]).contains(voucherStatus[voucher]!) }
    }
    var allLifecyclesAreWorking: Bool {
        Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in Set<LifecyclePhase>([.working]).contains(lifecyclePhase[voucher]!) }
    }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.participants) holder: Participant,
        @In(\Self.participants) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(transactionProviderState == ProviderPhase.initial)
        try #when(messages.contains(Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder))))
        try #when(messages.contains(Message.second(OtherMessage.first(CollectorPrepared(type: MessageKind.prepared, vc: collector)))))
        preparedParticipants.insert(holder)
        preparedParticipants.insert(collector)
    }

    @TLAName("VTPRedeem") @Action mutating func providerRedeem(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher]! == VoucherStatus.valid)
        try #when(lifecyclePhase[voucher]! == LifecyclePhase.working)
        try #when(transactionProviderState == ProviderPhase.initial)
        try #when(preparedParticipants == participants)
        transactionProviderState = ProviderPhase.done
        voucherStatus[voucher] = VoucherStatus.redeemed
        lifecyclePhase[voucher] = LifecyclePhase.done
        messages.insert(redeemMessage)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher]! == VoucherStatus.valid)
        try #when(lifecyclePhase[voucher]! == LifecyclePhase.working)
        try #when(transactionProviderState == ProviderPhase.initial)
        transactionProviderState = ProviderPhase.done
        messages.insert(abortMessage)
    }

    @TLAName("HPrepare") @Action mutating func holderPrepare(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(holderState[holder]! == ParticipantPhase.holding)
        holderState[holder] = ParticipantPhase.prepared
        messages.insert(Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder)))
    }

    @TLAName("HChooseToAbort") @Action mutating func holderChooseToAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(holderState[holder]! == ParticipantPhase.holding)
        holderState[holder] = ParticipantPhase.aborted
    }

    @TLAName("HRcvRedeemMsg") @Action mutating func holderReceivesRedeem(@In(\Self.holders) holder: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<VoucherStatus>([.valid, .redeemed]).contains(voucherStatus[voucher]!)
        })
        try #when(Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<LifecyclePhase>([.working, .done]).contains(lifecyclePhase[voucher]!)
        })
        try #when(holderState[holder]! == ParticipantPhase.holding)
        try #when(messages.contains(redeemMessage))
        holderState[holder] = ParticipantPhase.redeemed
    }

    @TLAName("HRcvAbortMsg") @Action mutating func holderReceivesAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(holderState[holder]! == ParticipantPhase.holding)
        try #when(messages.contains(abortMessage))
        holderState[holder] = ParticipantPhase.aborted
    }

    @TLAName("CPrepare") @Action mutating func collectorPrepare(@In(\Self.collectors) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(collectorState[collector]! == ParticipantPhase.waiting)
        collectorState[collector] = ParticipantPhase.prepared
        messages.insert(Message.second(OtherMessage.first(CollectorPrepared(type: MessageKind.prepared, vc: collector))))
    }

    @TLAName("CChooseToAbort") @Action mutating func collectorChooseToAbort(@In(\Self.collectors) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(collectorState[collector]! == ParticipantPhase.waiting)
        collectorState[collector] = ParticipantPhase.aborted
    }

    @TLAName("CRcvRedeemMsg") @Action mutating func collectorReceivesRedeem(@In(\Self.collectors) collector: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<VoucherStatus>([.valid, .redeemed]).contains(voucherStatus[voucher]!)
        })
        try #when(Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<LifecyclePhase>([.working, .done]).contains(lifecyclePhase[voucher]!)
        })
        try #when(collectorState[collector]! == ParticipantPhase.waiting)
        try #when(messages.contains(redeemMessage))
        collectorState[collector] = ParticipantPhase.redeemed
    }

    @TLAName("CRcvAbortMsg") @Action mutating func collectorReceivesAbort(@In(\Self.collectors) collector: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(collectorState[collector]! == ParticipantPhase.waiting)
        try #when(messages.contains(abortMessage))
        collectorState[collector] = ParticipantPhase.aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers && Set(holderState.keys) == holders
            && Set(collectorState.keys) == collectors
            && vouchers.allSatisfy { voucher in
                Set<VoucherStatus>([.valid, .redeemed]).contains(voucherStatus[voucher]!)
                    && Set<LifecyclePhase>([.working, .done]).contains(lifecyclePhase[voucher]!)
            }
            && holders.allSatisfy { holder in Set<ParticipantPhase>([.holding, .prepared, .redeemed, .aborted]).contains(holderState[holder]!) }
            && collectors.allSatisfy { collector in
                Set<ParticipantPhase>([.waiting, .prepared, .redeemed, .aborted]).contains(collectorState[collector]!)
            }
            && Set<ProviderPhase>([.initial, .done]).contains(transactionProviderState)
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                message == redeemMessage || message == abortMessage
                    || holders.contains { holder in message == Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder)) }
                    || collectors.contains { collector in message == Message.second(OtherMessage.first(CollectorPrepared(type: MessageKind.prepared, vc: collector))) }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        holders.allSatisfy { h in
            collectors.allSatisfy { c in
                !(holderState[h]! == ParticipantPhase.redeemed && collectorState[c]! == ParticipantPhase.aborted)
                    && !(holderState[h]! == ParticipantPhase.aborted && collectorState[c]! == ParticipantPhase.redeemed)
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
