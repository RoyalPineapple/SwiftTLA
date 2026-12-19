// A provider and a voucher holder exchange messages to cancel a voucher.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byihive/VoucherCancel.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("VoucherCancel") @TLAModel
package struct VoucherCancelModel {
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
        @TLAName("Cancel") case cancel
        @TLAName("Abort") case abort
    }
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

    @TLAName("vState") private(set) package var voucherStatus: TotalMap<Voucher, VoucherStatus>
    @TLAName("vlcState") private(set) package var lifecyclePhase: TotalMap<Voucher, LifecyclePhase>
    @TLAName("hState") private(set) package var holderState: TotalMap<Participant, ParticipantPhase>
    @TLAName("iState") private(set) package var issuerState: TotalMap<Participant, ParticipantPhase>
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = .initial
    @TLAName("vtpCPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, holders: Set<Participant>, issuers: Set<Participant>) {
        self.vouchers = vouchers
        self.holders = holders
        self.issuers = issuers
        voucherStatus = TotalMap(keys: vouchers, repeating: VoucherStatus.valid)
        lifecyclePhase = TotalMap(keys: vouchers, repeating: LifecyclePhase.working)
        holderState = TotalMap(keys: holders, repeating: ParticipantPhase.holding)
        issuerState = TotalMap(keys: issuers, repeating: ParticipantPhase.waiting)
    }

    var participants: Set<Participant> { holders.union(issuers) }
    var cancelMessage: Message { Message.cancel }
    var abortMessage: Message { Message.abort }

    var allVouchersAreValid: Bool {
        Set(voucherStatus.keys) == vouchers && vouchers.allSatisfy { voucher in voucherStatus[voucher] == .valid }
    }
    var allLifecyclesAreWorking: Bool {
        Set(lifecyclePhase.keys) == vouchers && vouchers.allSatisfy { voucher in lifecyclePhase[voucher] == .working }
    }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.participants) holder: Participant,
        @In(\Self.participants) issuer: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(transactionProviderState == .initial)
        try #when(messages.contains(Message.holderPrepared(vh: holder)))
        try #when(messages.contains(Message.issuerPrepared(vi: issuer)))
        preparedParticipants.insert(holder)
        preparedParticipants.insert(issuer)
    }

    @TLAName("VTPCancel") @Action mutating func providerCancel(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid)
        try #when(lifecyclePhase[voucher] == .working)
        try #when(transactionProviderState == .initial)
        try #when(preparedParticipants == participants)
        transactionProviderState = .done
        voucherStatus[voucher] = .cancelled
        lifecyclePhase[voucher] = .done
        messages.insert(cancelMessage)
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

    @TLAName("HRcvCancelMsg") @Action mutating func holderReceivesCancel(@In(\Self.holders) holder: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers)
        try #when(Set(lifecyclePhase.keys) == vouchers)
        try #when(holderState[holder] == .holding)
        try #when(messages.contains(cancelMessage))
        holderState[holder] = .cancelled
    }

    @TLAName("HRcvAbortMsg") @Action mutating func holderReceivesAbort(@In(\Self.holders) holder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(holderState[holder] == .holding)
        try #when(messages.contains(abortMessage))
        holderState[holder] = .aborted
    }

    @TLAName("IPrepare") @Action mutating func issuerPrepare(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(issuerState[issuer] == .waiting)
        issuerState[issuer] = .prepared
        messages.insert(Message.issuerPrepared(vi: issuer))
    }

    @TLAName("IChooseToAbort") @Action mutating func issuerChooseToAbort(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(issuerState[issuer] == .waiting)
        issuerState[issuer] = .aborted
    }

    @TLAName("IRcvCancelMsg") @Action mutating func issuerReceivesCancel(@In(\Self.issuers) issuer: Participant) throws {
        try #when(Set(voucherStatus.keys) == vouchers)
        try #when(Set(lifecyclePhase.keys) == vouchers)
        try #when(issuerState[issuer] == .waiting)
        try #when(messages.contains(cancelMessage))
        issuerState[issuer] = .cancelled
    }

    @TLAName("IRcvAbortMsg") @Action mutating func issuerReceivesAbort(@In(\Self.issuers) issuer: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(issuerState[issuer] == .waiting)
        try #when(messages.contains(abortMessage))
        issuerState[issuer] = .aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers && Set(holderState.keys) == holders
            && Set(issuerState.keys) == issuers
            && holders.allSatisfy { holder in Set<ParticipantPhase>([.holding, .prepared, .cancelled, .aborted]).contains(holderState[holder]) }
            && issuers.allSatisfy { issuer in Set<ParticipantPhase>([.waiting, .prepared, .cancelled, .aborted]).contains(issuerState[issuer]) }
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                message == cancelMessage || message == abortMessage
                    || holders.contains { holder in message == Message.holderPrepared(vh: holder) }
                    || issuers.contains { issuer in message == Message.issuerPrepared(vi: issuer) }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        holders.allSatisfy { h in
            issuers.allSatisfy { i in
                !(holderState[h] == .cancelled && issuerState[i] == .aborted)
                    && !(holderState[h] == .aborted && issuerState[i] == .cancelled)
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
