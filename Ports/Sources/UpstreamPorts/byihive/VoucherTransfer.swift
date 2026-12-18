// The transfer protocol moves a voucher between holders through prepare and completion steps.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/byihive/VoucherTransfer.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "VoucherTransfer")
package struct VoucherTransferModel {
    package enum Voucher: CaseIterable {
        case v1, v2, v3
    }
    package enum Participant: CaseIterable {
        case src1, src2, src3, dst1, dst2, dst3
    }
    package enum MessageKind: String, CaseIterable, Sendable {
        case abort = "Abort"
        case prepared = "Prepared"
        case transfer = "Transfer"
    }

    package struct SourcePrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vsh: Participant
    }
    package struct DestinationPrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vdh: Participant
    }
    package struct Broadcast: Hashable, Sendable { package let type: MessageKind }
    package typealias OtherMessage = OneOf<DestinationPrepared, Broadcast>
    package typealias Message = OneOf<SourcePrepared, OtherMessage>
    package enum VoucherStatus: String, CaseIterable {
        case valid
    }

    package enum LifecyclePhase: String, CaseIterable {
        case working
    }

    package enum ParticipantPhase: String, CaseIterable {
        case aborted, holding, prepared, transferred, waiting
    }

    package enum ProviderPhase: String, CaseIterable {
        case initial = "init"
        case done
    }

    @TLAName("V") package let vouchers: Set<Voucher>
    @TLAName("SH") package let sourceHolders: Set<Participant>
    @TLAName("DH") package let destinationHolders: Set<Participant>

    @TLAName("vState") private(set) package var voucherStatus: [Voucher: VoucherStatus]
    @TLAName("vlcState") private(set) package var lifecyclePhase: [Voucher: LifecyclePhase]
    @TLAName("shState") private(set) package var sourceHolderState: [Participant: ParticipantPhase]
    @TLAName("dhState") private(set) package var destinationHolderState: [Participant: ParticipantPhase]
    @TLAName("vtpState") private(set) package var transactionProviderState: ProviderPhase = ProviderPhase.initial
    @TLAName("vtpTPrepared") private(set) package var preparedParticipants: Set<Participant> = []
    @TLAName("msgs") private(set) package var messages: Set<Message> = []

    init(vouchers: Set<Voucher>, sourceHolders: Set<Participant>, destinationHolders: Set<Participant>) {
        self.vouchers = vouchers
        self.sourceHolders = sourceHolders
        self.destinationHolders = destinationHolders
        voucherStatus = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, VoucherStatus.valid)
        })
        lifecyclePhase = Dictionary(uniqueKeysWithValues: vouchers.map { member in
            (member, LifecyclePhase.working)
        })
        sourceHolderState = Dictionary(uniqueKeysWithValues: sourceHolders.map { member in
            (member, ParticipantPhase.holding)
        })
        destinationHolderState = Dictionary(uniqueKeysWithValues: destinationHolders.map { member in
            (member, ParticipantPhase.waiting)
        })
    }

    var participants: Set<Participant> { sourceHolders.union(destinationHolders) }
    var transferMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.transfer))) }
    var abortMessage: Message { Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort))) }

    var allVouchersAreValid: Bool { Dictionary.all(from: vouchers, to: Set<VoucherStatus>([.valid])).contains(voucherStatus) }
    var allLifecyclesAreWorking: Bool { Dictionary.all(from: vouchers, to: Set<LifecyclePhase>([.working])).contains(lifecyclePhase) }

    @TLAName("VTPRcvPrepared") @Action mutating func providerRecordsPreparedPair(
        @In(\Self.participants) sourceHolder: Participant,
        @In(\Self.participants) destinationHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(transactionProviderState == ProviderPhase.initial)
        try require(messages.contains(Message.first(SourcePrepared(type: MessageKind.prepared, vsh: sourceHolder))))
        try require(messages.contains(Message.second(OtherMessage.first(DestinationPrepared(type: MessageKind.prepared, vdh: destinationHolder)))))
        preparedParticipants.insert(sourceHolder)
        preparedParticipants.insert(destinationHolder)
    }

    @TLAName("VTPTransfer") @Action mutating func providerTransfer(@In(\Self.vouchers) voucher: Voucher) throws {
        try require(voucherStatus[voucher]! == VoucherStatus.valid)
        try require(lifecyclePhase[voucher]! == LifecyclePhase.working)
        try require(transactionProviderState == ProviderPhase.initial)
        try require(preparedParticipants == participants)
        transactionProviderState = ProviderPhase.done
        messages.insert(transferMessage)
    }

    @TLAName("VTPAbort") @Action mutating func providerAbort(@In(\Self.vouchers) voucher: Voucher) throws {
        try require(voucherStatus[voucher]! == VoucherStatus.valid)
        try require(lifecyclePhase[voucher]! == LifecyclePhase.working)
        try require(transactionProviderState == ProviderPhase.initial)
        transactionProviderState = ProviderPhase.done
        messages.insert(abortMessage)
    }

    @TLAName("SHPrepare") @Action mutating func sourcePrepare(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(sourceHolderState[sourceHolder]! == ParticipantPhase.holding)
        sourceHolderState[sourceHolder] = ParticipantPhase.prepared
        messages.insert(Message.first(SourcePrepared(type: MessageKind.prepared, vsh: sourceHolder)))
    }

    @TLAName("SHChooseToAbort") @Action mutating func sourceChooseToAbort(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(sourceHolderState[sourceHolder]! == ParticipantPhase.holding)
        sourceHolderState[sourceHolder] = ParticipantPhase.aborted
    }

    @TLAName("SHRcvTransferMsg") @Action mutating func sourceReceivesTransfer(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(sourceHolderState[sourceHolder]! == ParticipantPhase.holding)
        try require(messages.contains(transferMessage))
        sourceHolderState[sourceHolder] = ParticipantPhase.transferred
    }

    @TLAName("SHRcvAbortMsg") @Action mutating func sourceReceivesAbort(@In(\Self.sourceHolders) sourceHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(sourceHolderState[sourceHolder]! == ParticipantPhase.holding)
        try require(messages.contains(abortMessage))
        sourceHolderState[sourceHolder] = ParticipantPhase.aborted
    }

    @TLAName("DHPrepare") @Action mutating func destinationPrepare(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(destinationHolderState[destinationHolder]! == ParticipantPhase.waiting)
        destinationHolderState[destinationHolder] = ParticipantPhase.prepared
        messages.insert(Message.second(OtherMessage.first(DestinationPrepared(type: MessageKind.prepared, vdh: destinationHolder))))
    }

    @TLAName("DHChooseToAbort") @Action mutating func destinationChooseToAbort(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(destinationHolderState[destinationHolder]! == ParticipantPhase.waiting)
        destinationHolderState[destinationHolder] = ParticipantPhase.aborted
    }

    @TLAName("DHRcvTransferMsg") @Action mutating func destinationReceivesTransfer(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(destinationHolderState[destinationHolder]! == ParticipantPhase.waiting)
        try require(messages.contains(transferMessage))
        destinationHolderState[destinationHolder] = ParticipantPhase.holding
    }

    @TLAName("DHRcvAbortMsg") @Action mutating func destinationReceivesAbort(@In(\Self.destinationHolders) destinationHolder: Participant) throws {
        try require(allVouchersAreValid)
        try require(allLifecyclesAreWorking)
        try require(destinationHolderState[destinationHolder]! == ParticipantPhase.waiting)
        try require(messages.contains(abortMessage))
        destinationHolderState[destinationHolder] = ParticipantPhase.aborted
    }

    @TLAName("VTPTypeOK") @Invariant var typeOK: Bool {
        Dictionary.all(from: vouchers, to: Set<VoucherStatus>([.valid])).contains(voucherStatus)
            && Dictionary.all(from: vouchers, to: Set<LifecyclePhase>([.working])).contains(lifecyclePhase)
            && Dictionary.all(from: sourceHolders, to: Set<ParticipantPhase>([.holding, .prepared, .transferred, .aborted])).contains(sourceHolderState)
            && Dictionary.all(from: destinationHolders, to: Set<ParticipantPhase>([.waiting, .prepared, .holding, .aborted])).contains(destinationHolderState)
            && Set<ProviderPhase>([.initial, .done]).contains(transactionProviderState)
            && preparedParticipants.isSubset(of: participants)
            && messages.allSatisfy { message in
                message == transferMessage || message == abortMessage
                    || sourceHolders.contains { sourceHolder in message == Message.first(SourcePrepared(type: MessageKind.prepared, vsh: sourceHolder)) }
                    || destinationHolders.contains { destinationHolder in message == Message.second(OtherMessage.first(DestinationPrepared(type: MessageKind.prepared, vdh: destinationHolder))) }
            }
    }

    @TLAName("VTPConsistent") @Invariant var consistent: Bool {
        sourceHolders.allSatisfy { sh in
            destinationHolders.allSatisfy { dh in
                !(sourceHolderState[sh]! == ParticipantPhase.transferred && destinationHolderState[dh]! == ParticipantPhase.aborted)
                    && !(sourceHolderState[sh]! == ParticipantPhase.aborted && destinationHolderState[dh]! == ParticipantPhase.holding)
            }
        }
    }
}

package enum VoucherTransferChecks {
    package typealias Run = VoucherTransferModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], sourceHolders: [.src1, .src2, .src3], destinationHolders: [.dst1, .dst2, .dst3]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)

    package static let singleVoucher = Run.run("SingleVoucher",
        configuration: .init(vouchers: [.v1], sourceHolders: [.src1], destinationHolders: [.dst1]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)
}
