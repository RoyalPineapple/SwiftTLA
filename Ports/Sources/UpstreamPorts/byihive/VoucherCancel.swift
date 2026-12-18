// A provider and a voucher holder exchange messages to cancel a voucher.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byihive/VoucherCancel.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "VoucherCancel")
package struct VoucherCancelModel {
    package enum Voucher: CaseIterable {
        case v1, v2, v3
    }
    package enum Participant: CaseIterable {
        case holder1, holder2, holder3, issuer1, issuer2, issuer3
    }
    package enum MessageKind: String, CaseIterable, Sendable {
        case abort = "Abort"
        case cancel = "Cancel"
        case prepared = "Prepared"
    }

    package struct HolderPrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vh: Participant
    }
    package struct IssuerPrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vi: Participant
    }
    package struct Broadcast: Hashable, Sendable { package let type: MessageKind }
    package typealias OtherMessage = OneOf<IssuerPrepared, Broadcast>
    package typealias Message = OneOf<HolderPrepared, OtherMessage>
    package enum VoucherStatus: String, CaseIterable {
        case cancelled, valid
    }

    package enum LifecyclePhase: String, CaseIterable {
        case done, working
    }

    package enum ParticipantPhase: String, CaseIterable {
        case aborted, cancelled, holding, prepared, waiting
    }

    package enum ProviderPhase: String, CaseIterable {
        case initial = "init"
        case done
    }

    @TLAName("V") package let vouchers: Set<Voucher>
    @TLAName("H") package let holders: Set<Participant>
    @TLAName("I") package let issuers: Set<Participant>

    @TLAName("vState") private(set) package var voucherStatus: [Voucher: VoucherStatus]
    @TLAName("vlcState") private(set) package var lifecyclePhase: [Voucher: LifecyclePhase]
    @TLAName("hState") private(set) package var holderState: [Participant: ParticipantPhase]
    @TLAName("iState") private(set) package var issuerState: [Participant: ParticipantPhase]
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = ProviderPhase.initial
    @TLAName("vtpCPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, holders: Set<Participant>, issuers: Set<Participant>) {
        self.vouchers = vouchers
        self.holders = holders
        self.issuers = issuers
        voucherStatus = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, VoucherStatus.valid)
        })
        lifecyclePhase = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, LifecyclePhase.working)
        })
        holderState = Dictionary(uniqueKeysWithValues: holders.map { member in
            (member, ParticipantPhase.holding)
        })
        issuerState = Dictionary(uniqueKeysWithValues: issuers.map { member in
            (member, ParticipantPhase.waiting)
        })
    }

    var participants: Set<Participant> { holders.union(issuers) }
    var cancelMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.cancel))) }
    var abortMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort))) }

    var allVouchersAreValid: Bool { Dictionary.all(from: vouchers, to: Set<VoucherStatus>([.valid])).contains(voucherStatus) }
    var allLifecyclesAreWorking: Bool { Dictionary.all(from: vouchers, to: Set<LifecyclePhase>([.working])).contains(lifecyclePhase) }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.participants) holder: Participant,
        @In(\Self.participants) issuer: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(transactionProviderState == ProviderPhase.initial)
        try require(messages.contains(Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder))))
        try require(messages.contains(Message.second(OtherMessage.first(IssuerPrepared(type: MessageKind.prepared, vi: issuer)))))
        preparedParticipants.insert(holder)
        preparedParticipants.insert(issuer)
    }

    @TLAName("VTPCancel") @Action mutating func providerCancel(@In(\Self.vouchers) voucher: Voucher) throws {
        try require(voucherStatus[voucher]! == VoucherStatus.valid)
        try require(lifecyclePhase[voucher]! == LifecyclePhase.working)
        try require(transactionProviderState == ProviderPhase.initial)
        try require(preparedParticipants == participants)
        transactionProviderState = ProviderPhase.done
        voucherStatus[voucher] = VoucherStatus.cancelled
        lifecyclePhase[voucher] = LifecyclePhase.done
        messages.insert(cancelMessage)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try require(voucherStatus[voucher]! == VoucherStatus.valid)
        try require(lifecyclePhase[voucher]! == LifecyclePhase.working)
        try require(transactionProviderState == ProviderPhase.initial)
        transactionProviderState = ProviderPhase.done
        messages.insert(abortMessage)
    }

    @TLAName("HPrepare") @Action mutating func holderPrepare(@In(\Self.holders) holder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(holderState[holder]! == ParticipantPhase.holding)
        holderState[holder] = ParticipantPhase.prepared
        messages.insert(Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder)))
    }

    @TLAName("HChooseToAbort") @Action mutating func holderChooseToAbort(@In(\Self.holders) holder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(holderState[holder]! == ParticipantPhase.holding)
        holderState[holder] = ParticipantPhase.aborted
    }

    @TLAName("HRcvCancelMsg") @Action mutating func holderReceivesCancel(@In(\Self.holders) holder: Participant) throws {
        try require(Dictionary.all(from: vouchers, to: Set<VoucherStatus>([.valid, .cancelled])).contains(voucherStatus))
        try require(Dictionary.all(from: vouchers, to: Set<LifecyclePhase>([.working, .done])).contains(lifecyclePhase))
        try require(holderState[holder]! == ParticipantPhase.holding)
        try require(messages.contains(cancelMessage))
        holderState[holder] = ParticipantPhase.cancelled
    }

    @TLAName("HRcvAbortMsg") @Action mutating func holderReceivesAbort(@In(\Self.holders) holder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(holderState[holder]! == ParticipantPhase.holding)
        try require(messages.contains(abortMessage))
        holderState[holder] = ParticipantPhase.aborted
    }

    @TLAName("IPrepare") @Action mutating func issuerPrepare(@In(\Self.issuers) issuer: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(issuerState[issuer]! == ParticipantPhase.waiting)
        issuerState[issuer] = ParticipantPhase.prepared
        messages.insert(Message.second(OtherMessage.first(IssuerPrepared(type: MessageKind.prepared, vi: issuer))))
    }

    @TLAName("IChooseToAbort") @Action mutating func issuerChooseToAbort(@In(\Self.issuers) issuer: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(issuerState[issuer]! == ParticipantPhase.waiting)
        issuerState[issuer] = ParticipantPhase.aborted
    }

    @TLAName("IRcvCancelMsg") @Action mutating func issuerReceivesCancel(@In(\Self.issuers) issuer: Participant) throws {
        try require(Dictionary.all(from: vouchers, to: Set<VoucherStatus>([.valid, .cancelled])).contains(voucherStatus))
        try require(Dictionary.all(from: vouchers, to: Set<LifecyclePhase>([.working, .done])).contains(lifecyclePhase))
        try require(issuerState[issuer]! == ParticipantPhase.waiting)
        try require(messages.contains(cancelMessage))
        issuerState[issuer] = ParticipantPhase.cancelled
    }

    @TLAName("IRcvAbortMsg") @Action mutating func issuerReceivesAbort(@In(\Self.issuers) issuer: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(issuerState[issuer]! == ParticipantPhase.waiting)
        try require(messages.contains(abortMessage))
        issuerState[issuer] = ParticipantPhase.aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Dictionary.all(from: vouchers, to: Set<VoucherStatus>([.valid, .cancelled])).contains(voucherStatus)
            && Dictionary.all(from: vouchers, to: Set<LifecyclePhase>([.working, .done])).contains(lifecyclePhase)
            && Dictionary.all(from: holders, to: Set<ParticipantPhase>([.holding, .prepared, .cancelled, .aborted])).contains(holderState)
            && Dictionary.all(from: issuers, to: Set<ParticipantPhase>([.waiting, .prepared, .cancelled, .aborted])).contains(issuerState)
            && Set<ProviderPhase>([.initial, .done]).contains(transactionProviderState)
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                message == cancelMessage || message == abortMessage
                    || holders.contains { holder in message == Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder)) }
                    || issuers.contains { issuer in message == Message.second(OtherMessage.first(IssuerPrepared(type: MessageKind.prepared, vi: issuer))) }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        holders.allSatisfy { h in
            issuers.allSatisfy { i in
                !(holderState[h]! == ParticipantPhase.cancelled && issuerState[i]! == ParticipantPhase.aborted)
                    && !(holderState[h]! == ParticipantPhase.aborted && issuerState[i]! == ParticipantPhase.cancelled)
            }
        }
    }
}

package enum VoucherCancelChecks {
    package typealias Run = VoucherCancelModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], issuers: [.issuer1, .issuer2, .issuer3]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)

    package static let singleVoucher = Run.run("SingleVoucher",
        configuration: .init(vouchers: [.v1], holders: [.holder1], issuers: [.issuer1]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)
}
