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

    package enum HolderPhase: String, CaseIterable {
        case waiting, prepared, holding, aborted
    }

    package enum IssuerPhase: String, CaseIterable {
        case waiting, prepared, issued, aborted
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
    @TLAName("hState") private(set) package var holderState: TotalMap<Participant, HolderPhase>
    @TLAName("iState") private(set) package var issuerState: TotalMap<Participant, IssuerPhase>
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = .initial
    @TLAName("vtpIPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, holders: Set<Participant>, issuers: Set<Participant>) {
        self.vouchers = vouchers
        self.holders = holders
        self.issuers = issuers
        voucherStatus = TotalMap(keys: vouchers, repeating: VoucherStatus.phantom)
        lifecyclePhase = TotalMap(keys: vouchers, repeating: LifecyclePhase.initial)
        holderState = TotalMap(keys: holders, repeating: HolderPhase.waiting)
        issuerState = TotalMap(keys: issuers, repeating: IssuerPhase.waiting)
    }

    var participants: Set<Participant> { holders.union(issuers) }

    var allVouchersAreUnissued: Bool {
        Set(voucherStatus.keys) == vouchers && voucherStatus.values.allSatisfy { $0 == .phantom }
    }
    var allLifecyclesAreInitial: Bool {
        Set(lifecyclePhase.keys) == vouchers && lifecyclePhase.values.allSatisfy { $0 == .initial }
    }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.holders) holder: Participant,
        @In(\Self.issuers) issuer: Participant) throws {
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
        messages.insert(Message.issue)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .phantom)
        try #when(lifecyclePhase[voucher] == .initial)
        try #when(transactionProviderState == .initial)
        transactionProviderState = .done
        messages.insert(Message.abort)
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
        try #when(messages.contains(Message.issue))
        holderState[holder] = .holding
    }

    @TLAName("HRcvAbortMsg") @Action mutating func holderReceivesAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(holderState[holder] == .waiting)
        try #when(messages.contains(Message.abort))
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
        try #when(messages.contains(Message.issue))
        issuerState[issuer] = .issued
    }

    @TLAName("IRcvAbortMsg") @Action mutating func issuerReceivesAbort(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreUnissued)
        try #when(allLifecyclesAreInitial)
        try #when(issuerState[issuer] == .waiting)
        try #when(messages.contains(Message.abort))
        issuerState[issuer] = .aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers && Set(holderState.keys) == holders
            && Set(issuerState.keys) == issuers
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                switch message {
                case .holderPrepared(let sender): holders.contains(sender)
                case .issuerPrepared(let sender): issuers.contains(sender)
                case .issue: true
                case .abort: true
                }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        !(holderState.values.contains(.holding) && issuerState.values.contains(.aborted))
            && !(holderState.values.contains(.aborted) && issuerState.values.contains(.issued))
    }
    @TLAName("VSpec") @Refinement
    var lifeCycle: (configuration: VoucherLifeCycleModel.Configuration, state: VoucherLifeCycleModel.State) {
        (configuration: .init(vouchers: SwiftTLA.formalProjection(vouchers)),
         state: .init(voucherStatus: SwiftTLA.formalProjection(voucherStatus), lifecyclePhase: SwiftTLA.formalProjection(lifecyclePhase)))
    }
}
