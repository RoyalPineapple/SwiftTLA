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
    // Upstream messages are records with a `type` field. The two prepared messages share the
    // type "Prepared" upstream; here each kind of sender has its own tag so the cases stay distinct.
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("HolderPrepared") case holderPrepared(vh: Participant)
        @TLAName("IssuerPrepared") case issuerPrepared(vi: Participant)
        @TLAName("Issue") case issue
        @TLAName("Abort") case abort
    }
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

    @TLAName("vState") private(set) package var voucherStatus: TotalMap<Voucher, VoucherStatus>
    @TLAName("vlcState") private(set) package var lifecyclePhase: TotalMap<Voucher, LifecyclePhase>
    @TLAName("hState") private(set) package var holderState: TotalMap<Participant, ParticipantPhase>
    @TLAName("iState") private(set) package var issuerState: TotalMap<Participant, ParticipantPhase>
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = .initial
    @TLAName("vtpIPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, holders: Set<Participant>, issuers: Set<Participant>) {
        self.vouchers = vouchers
        self.holders = holders
        self.issuers = issuers
        voucherStatus = TotalMap(keys: vouchers, repeating: VoucherStatus.phantom)
        lifecyclePhase = TotalMap(keys: vouchers, repeating: LifecyclePhase.initial)
        holderState = TotalMap(keys: holders, repeating: ParticipantPhase.waiting)
        issuerState = TotalMap(keys: issuers, repeating: ParticipantPhase.waiting)
    }

    var participants: Set<Participant> { holders.union(issuers) }
    var issueMessage: Message { Message.issue }
    var abortMessage: Message { Message.abort }

    var allVouchersAreUnissued: Bool {
        Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in voucherStatus[voucher] == .phantom }
    }
    var allLifecyclesAreInitial: Bool {
        Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in lifecyclePhase[voucher] == .initial }
    }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.participants) holder: Participant,
        @In(\Self.participants) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(transactionProviderState == .initial)
        try #when(messages.contains(Message.holderPrepared(vh: holder)))
        try #when(messages.contains(Message.issuerPrepared(vi: issuer)))
        preparedParticipants.insert(holder)
        preparedParticipants.insert(issuer)
    }

    @TLAName("VTPIssue") @Action mutating func providerIssue(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .phantom)
        try #when(lifecyclePhase[voucher] == .initial)
        try #when(transactionProviderState == .initial)
        try #when(preparedParticipants == participants)
        transactionProviderState = .done
        voucherStatus[voucher] = .valid
        lifecyclePhase[voucher] = .working
        messages.insert(issueMessage)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .phantom)
        try #when(lifecyclePhase[voucher] == .initial)
        try #when(transactionProviderState == .initial)
        transactionProviderState = .done
        messages.insert(abortMessage)
    }

    @TLAName("HPrepare") @Action mutating func holderPrepare(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(holderState[holder] == .waiting)
        holderState[holder] = .prepared
        messages.insert(Message.holderPrepared(vh: holder))
    }

    @TLAName("HChooseToAbort") @Action mutating func holderChooseToAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(holderState[holder] == .waiting)
        holderState[holder] = .aborted
    }

    @TLAName("HRcvIssueMsg") @Action mutating func holderReceivesIssue(@In(\Self.holders) holder: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers)
        try #when(Set(lifecyclePhase.keys) == vouchers)
        try #when(holderState[holder] == .waiting)
        try #when(messages.contains(issueMessage))
        holderState[holder] = .holding
    }

    @TLAName("HRcvAbortMsg") @Action mutating func holderReceivesAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(holderState[holder] == .waiting)
        try #when(messages.contains(abortMessage))
        holderState[holder] = .aborted
    }

    @TLAName("IPrepare") @Action mutating func issuerPrepare(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(issuerState[issuer] == .waiting)
        issuerState[issuer] = .prepared
        messages.insert(Message.issuerPrepared(vi: issuer))
    }

    @TLAName("IChooseToAbort") @Action mutating func issuerChooseToAbort(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(issuerState[issuer] == .waiting)
        issuerState[issuer] = .aborted
    }

    @TLAName("IRcvIssueMsg") @Action mutating func issuerReceivesIssue(@In(\Self.issuers) issuer: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers)
        try #when(Set(lifecyclePhase.keys) == vouchers)
        try #when(issuerState[issuer] == .waiting)
        try #when(messages.contains(issueMessage))
        issuerState[issuer] = .issued
    }

    @TLAName("IRcvAbortMsg") @Action mutating func issuerReceivesAbort(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(issuerState[issuer] == .waiting)
        try #when(messages.contains(abortMessage))
        issuerState[issuer] = .aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers && Set(holderState.keys) == holders
            && Set(issuerState.keys) == issuers
            && holders.allSatisfy { holder in Set<ParticipantPhase>([.waiting, .prepared, .holding, .aborted]).contains(holderState[holder]) }
            && issuers.allSatisfy { issuer in Set<ParticipantPhase>([.waiting, .prepared, .issued, .aborted]).contains(issuerState[issuer]) }
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                message == issueMessage || message == abortMessage
                    || holders.contains { holder in message == Message.holderPrepared(vh: holder) }
                    || issuers.contains { issuer in message == Message.issuerPrepared(vi: issuer) }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        holders.allSatisfy { h in
            issuers.allSatisfy { i in
                !(holderState[h] == .holding && issuerState[i] == .aborted)
                    && !(holderState[h] == .aborted && issuerState[i] == .issued)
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
