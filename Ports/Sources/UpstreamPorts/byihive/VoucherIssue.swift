// A voucher moves from its issuer to a holder through a prepare-and-complete exchange.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byihive/VoucherIssue.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("VoucherIssue") @TLAModel
package struct VoucherIssueModel {
    package enum Voucher: CaseIterable {
        case v1, v2, v3
    }
    package enum Participant: CaseIterable {
        case holder1, holder2, holder3, issuer1, issuer2, issuer3
    }
    package enum MessageKind: String, CaseIterable, Sendable {
        case abort = "Abort"
        case issue = "Issue"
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
        case phantom, valid
    }

    package enum LifecyclePhase: String, CaseIterable {
        case initial = "init"
        case working
    }

    package enum ParticipantPhase: String, CaseIterable {
        case aborted, holding, issued, prepared, waiting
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
    @TLAName("vtpIPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, holders: Set<Participant>, issuers: Set<Participant>) {
        self.vouchers = vouchers
        self.holders = holders
        self.issuers = issuers
        voucherStatus = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, VoucherStatus.phantom)
        })
        lifecyclePhase = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, LifecyclePhase.initial)
        })
        holderState = Dictionary(uniqueKeysWithValues: holders.map { member in
            (member, ParticipantPhase.waiting)
        })
        issuerState = Dictionary(uniqueKeysWithValues: issuers.map { member in
            (member, ParticipantPhase.waiting)
        })
    }

    var participants: Set<Participant> { holders.union(issuers) }
    var issueMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.issue))) }
    var abortMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort))) }

    var allVouchersAreUnissued: Bool {
        Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in Set<VoucherStatus>([.phantom]).contains(voucherStatus[voucher]!) }
    }
    var allLifecyclesAreInitial: Bool {
        Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in Set<LifecyclePhase>([.initial]).contains(lifecyclePhase[voucher]!) }
    }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.participants) holder: Participant,
        @In(\Self.participants) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(transactionProviderState == ProviderPhase.initial)
        try #when(messages.contains(Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder))))
        try #when(messages.contains(Message.second(OtherMessage.first(IssuerPrepared(type: MessageKind.prepared, vi: issuer)))))
        preparedParticipants.insert(holder)
        preparedParticipants.insert(issuer)
    }

    @TLAName("VTPIssue") @Action mutating func providerIssue(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher]! == VoucherStatus.phantom)
        try #when(lifecyclePhase[voucher]! == LifecyclePhase.initial)
        try #when(transactionProviderState == ProviderPhase.initial)
        try #when(preparedParticipants == participants)
        transactionProviderState = ProviderPhase.done
        voucherStatus[voucher] = VoucherStatus.valid
        lifecyclePhase[voucher] = LifecyclePhase.working
        messages.insert(issueMessage)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher]! == VoucherStatus.phantom)
        try #when(lifecyclePhase[voucher]! == LifecyclePhase.initial)
        try #when(transactionProviderState == ProviderPhase.initial)
        transactionProviderState = ProviderPhase.done
        messages.insert(abortMessage)
    }

    @TLAName("HPrepare") @Action mutating func holderPrepare(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(holderState[holder]! == ParticipantPhase.waiting)
        holderState[holder] = ParticipantPhase.prepared
        messages.insert(Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder)))
    }

    @TLAName("HChooseToAbort") @Action mutating func holderChooseToAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(holderState[holder]! == ParticipantPhase.waiting)
        holderState[holder] = ParticipantPhase.aborted
    }

    @TLAName("HRcvIssueMsg") @Action mutating func holderReceivesIssue(@In(\Self.holders) holder: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<VoucherStatus>([.phantom, .valid]).contains(voucherStatus[voucher]!)
        })
        try #when(Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<LifecyclePhase>([.initial, .working]).contains(lifecyclePhase[voucher]!)
        })
        try #when(holderState[holder]! == ParticipantPhase.waiting)
        try #when(messages.contains(issueMessage))
        holderState[holder] = ParticipantPhase.holding
    }

    @TLAName("HRcvAbortMsg") @Action mutating func holderReceivesAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(holderState[holder]! == ParticipantPhase.waiting)
        try #when(messages.contains(abortMessage))
        holderState[holder] = ParticipantPhase.aborted
    }

    @TLAName("IPrepare") @Action mutating func issuerPrepare(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(issuerState[issuer]! == ParticipantPhase.waiting)
        issuerState[issuer] = ParticipantPhase.prepared
        messages.insert(Message.second(OtherMessage.first(IssuerPrepared(type: MessageKind.prepared, vi: issuer))))
    }

    @TLAName("IChooseToAbort") @Action mutating func issuerChooseToAbort(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(issuerState[issuer]! == ParticipantPhase.waiting)
        issuerState[issuer] = ParticipantPhase.aborted
    }

    @TLAName("IRcvIssueMsg") @Action mutating func issuerReceivesIssue(@In(\Self.issuers) issuer: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<VoucherStatus>([.phantom, .valid]).contains(voucherStatus[voucher]!)
        })
        try #when(Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in
            Set<LifecyclePhase>([.initial, .working]).contains(lifecyclePhase[voucher]!)
        })
        try #when(issuerState[issuer]! == ParticipantPhase.waiting)
        try #when(messages.contains(issueMessage))
        issuerState[issuer] = ParticipantPhase.issued
    }

    @TLAName("IRcvAbortMsg") @Action mutating func issuerReceivesAbort(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(issuerState[issuer]! == ParticipantPhase.waiting)
        try #when(messages.contains(abortMessage))
        issuerState[issuer] = ParticipantPhase.aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers && Set(holderState.keys) == holders
            && Set(issuerState.keys) == issuers
            && vouchers.allSatisfy { voucher in
                Set<VoucherStatus>([.phantom, .valid]).contains(voucherStatus[voucher]!)
                    && Set<LifecyclePhase>([.initial, .working]).contains(lifecyclePhase[voucher]!)
            }
            && holders.allSatisfy { holder in Set<ParticipantPhase>([.waiting, .prepared, .holding, .aborted]).contains(holderState[holder]!) }
            && issuers.allSatisfy { issuer in Set<ParticipantPhase>([.waiting, .prepared, .issued, .aborted]).contains(issuerState[issuer]!) }
            && Set<ProviderPhase>([.initial, .done]).contains(transactionProviderState)
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                message == issueMessage || message == abortMessage
                    || holders.contains { holder in message == Message.first(HolderPrepared(type: MessageKind.prepared, vh: holder)) }
                    || issuers.contains { issuer in message == Message.second(OtherMessage.first(IssuerPrepared(type: MessageKind.prepared, vi: issuer))) }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        holders.allSatisfy { h in
            issuers.allSatisfy { i in
                !(holderState[h]! == ParticipantPhase.holding && issuerState[i]! == ParticipantPhase.aborted)
                    && !(holderState[h]! == ParticipantPhase.aborted && issuerState[i]! == ParticipantPhase.issued)
            }
        }
    }
    @TLAName("VSpec") @Refinement
    var lifeCycle: (configuration: VoucherLifeCycleModel.Configuration, state: VoucherLifeCycleModel.State) {
        (configuration: .init(vouchers: SwiftTLA.formalProjection(vouchers)),
         state: .init(voucherStatus: SwiftTLA.formalProjection(voucherStatus), lifecyclePhase: SwiftTLA.formalProjection(lifecyclePhase)))
    }
}

package enum VoucherIssueChecks {
    package typealias Run = VoucherIssueModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], issuers: [.issuer1, .issuer2, .issuer3]),
        checking: [.VTPTypeOK, .VTPConsistent, .VSpec], deadlock: nil)

    package static let singleVoucher = Run.run("SingleVoucher",
        configuration: .init(vouchers: [.v1], holders: [.holder1], issuers: [.issuer1]),
        checking: [.VTPTypeOK, .VTPConsistent, .VSpec], deadlock: nil)
}
