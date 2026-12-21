// The transfer protocol moves a voucher between holders through prepare and completion steps.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byihive/VoucherTransfer.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("VoucherTransfer") @TLAModel
package struct VoucherTransferModel {
    package enum Voucher: CaseIterable {
        case v1, v2, v3
    }
    package enum Participant: CaseIterable {
        case src1, src2, src3, dst1, dst2, dst3
    }

    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("SourcePrepared") case sourcePrepared(vsh: Participant)
        @TLAName("DestinationPrepared") case destinationPrepared(vdh: Participant)
        @TLAName("Transfer") case transfer
        @TLAName("Abort") case abort
    }
    package enum VoucherStatus: String, CaseIterable {
        case valid
    }

    package enum LifecyclePhase: String, CaseIterable {
        case working
    }

    package enum SourceHolderPhase: String, CaseIterable {
        case holding, prepared, transferred, aborted
    }

    package enum DestinationHolderPhase: String, CaseIterable {
        case waiting, prepared, holding, aborted
    }

    package enum ProviderPhase: String, CaseIterable {
        case initial = "init"
        case done
    }

    @TLAName("V") package let vouchers: Set<Voucher>
    @TLAName("SH") package let sourceHolders: Set<Participant>
    @TLAName("DH") package let destinationHolders: Set<Participant>

    @TLAName("vState") private(set) package var voucherStatus: TotalMap<Voucher, VoucherStatus>
    @TLAName("vlcState") private(set) package var lifecyclePhase: TotalMap<Voucher, LifecyclePhase>
    @TLAName("shState") private(set) package var sourceHolderState: TotalMap<Participant, SourceHolderPhase>
    @TLAName("dhState") private(set) package var destinationHolderState: TotalMap<Participant, DestinationHolderPhase>
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = .initial
    @TLAName("vtpTPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, sourceHolders: Set<Participant>, destinationHolders: Set<Participant>) {
        self.vouchers = vouchers
        self.sourceHolders = sourceHolders
        self.destinationHolders = destinationHolders
        voucherStatus = TotalMap(keys: vouchers, repeating: VoucherStatus.valid)
        lifecyclePhase = TotalMap(keys: vouchers, repeating: LifecyclePhase.working)
        sourceHolderState = TotalMap(keys: sourceHolders, repeating: SourceHolderPhase.holding)
        destinationHolderState = TotalMap(keys: destinationHolders, repeating: DestinationHolderPhase.waiting)
    }

    var participants: Set<Participant> { sourceHolders.union(destinationHolders) }

    var allVouchersAreValid: Bool {
        Set(voucherStatus.keys) == vouchers
    }
    var allLifecyclesAreWorking: Bool {
        Set(lifecyclePhase.keys) == vouchers
    }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.sourceHolders) sourceHolder: Participant,
        @In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(transactionProviderState == .initial)
        try #when(messages.contains(Message.sourcePrepared(vsh: sourceHolder)))
        try #when(messages.contains(Message.destinationPrepared(vdh: destinationHolder)))
        preparedParticipants.insert(sourceHolder)
        preparedParticipants.insert(destinationHolder)
    }

    @TLAName("VTPTransfer") @Action mutating func providerTransfer(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid)
        try #when(lifecyclePhase[voucher] == .working)
        try #when(transactionProviderState == .initial)
        try #when(preparedParticipants == participants)
        transactionProviderState = .done
        messages.insert(Message.transfer)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try #when(voucherStatus[voucher] == .valid)
        try #when(lifecyclePhase[voucher] == .working)
        try #when(transactionProviderState == .initial)
        transactionProviderState = .done
        messages.insert(Message.abort)
    }

    @TLAName("SHPrepare") @Action mutating func sourcePrepare(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(sourceHolderState[sourceHolder] == .holding)
        sourceHolderState[sourceHolder] = .prepared
        messages.insert(Message.sourcePrepared(vsh: sourceHolder))
    }

    @TLAName("SHChooseToAbort") @Action mutating func sourceChooseToAbort(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(sourceHolderState[sourceHolder] == .holding)
        sourceHolderState[sourceHolder] = .aborted
    }

    @TLAName("SHRcvTransferMsg") @Action mutating func sourceReceivesTransfer(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(sourceHolderState[sourceHolder] == .holding)
        try #when(messages.contains(Message.transfer))
        sourceHolderState[sourceHolder] = .transferred
    }

    @TLAName("SHRcvAbortMsg") @Action mutating func sourceReceivesAbort(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(sourceHolderState[sourceHolder] == .holding)
        try #when(messages.contains(Message.abort))
        sourceHolderState[sourceHolder] = .aborted
    }

    @TLAName("DHPrepare") @Action mutating func destinationPrepare(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(destinationHolderState[destinationHolder] == .waiting)
        destinationHolderState[destinationHolder] = .prepared
        messages.insert(Message.destinationPrepared(vdh: destinationHolder))
    }

    @TLAName("DHChooseToAbort") @Action mutating func destinationChooseToAbort(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(destinationHolderState[destinationHolder] == .waiting)
        destinationHolderState[destinationHolder] = .aborted
    }

    @TLAName("DHRcvTransferMsg") @Action mutating func destinationReceivesTransfer(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(destinationHolderState[destinationHolder] == .waiting)
        try #when(messages.contains(Message.transfer))
        destinationHolderState[destinationHolder] = .holding
    }

    @TLAName("DHRcvAbortMsg") @Action mutating func destinationReceivesAbort(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try #when(allVouchersAreValid)
        try #when(allLifecyclesAreWorking)
        try #when(destinationHolderState[destinationHolder] == .waiting)
        try #when(messages.contains(Message.abort))
        destinationHolderState[destinationHolder] = .aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Set(voucherStatus.keys) == vouchers && Set(lifecyclePhase.keys) == vouchers && Set(sourceHolderState.keys) == sourceHolders
            && Set(destinationHolderState.keys) == destinationHolders
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                switch message {
                case .sourcePrepared(let sender): sourceHolders.contains(sender)
                case .destinationPrepared(let sender): destinationHolders.contains(sender)
                case .transfer: true
                case .abort: true
                }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        !(sourceHolderState.values.contains(.transferred) && destinationHolderState.values.contains(.aborted))
            && !(sourceHolderState.values.contains(.aborted) && destinationHolderState.values.contains(.holding))
    }
}
