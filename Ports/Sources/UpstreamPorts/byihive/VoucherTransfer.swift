// The transfer protocol moves a voucher between holders through prepare and completion steps.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byihive/VoucherTransfer.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum VoucherTransferModel {
    package enum Voucher: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case v1, v2, v3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .v1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Participant: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case src1, src2, src3, dst1, dst2, dst3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .src1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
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
    package enum VoucherStatus: String, CaseIterable, FormalCollectionElement {
        case valid
    }

    package enum LifecyclePhase: String, CaseIterable, FormalCollectionElement {
        case working
    }

    package enum ParticipantPhase: String, CaseIterable, FormalCollectionElement {
        case aborted, holding, prepared, transferred, waiting
    }

    package enum ProviderPhase: String, CaseIterable, FormalCollectionElement {
        case initial = "init"
        case done
    }

    package struct Configuration {
        @TLAName("V") package let vouchers: FormalSet<Voucher>
        @TLAName("SH") package let sourceHolders: FormalSet<Participant>
        @TLAName("DH") package let destinationHolders: FormalSet<Participant>
    }

    package struct State {
        @TLAName("vState") package var voucherStatus: FormalDictionary<Voucher, VoucherStatus>
        @TLAName("vlcState") package var lifecyclePhase: FormalDictionary<Voucher, LifecyclePhase>
        @TLAName("shState") package var sourceHolderState: FormalDictionary<Participant, ParticipantPhase>
        @TLAName("dhState") package var destinationHolderState: FormalDictionary<Participant, ParticipantPhase>
        @TLAName("vtpState") package var transactionProviderState: ProviderPhase = ProviderPhase.initial
        @TLAName("vtpTPrepared") package var preparedParticipants: FormalSet<Participant>
        @TLAName("msgs") package var messages: FormalSet<Message>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("VTPRcvPrepared") case providerRecordsPreparedPair(sourceHolder: Participant, destinationHolder: Participant)
        @TLAName("VTPTransfer") case providerTransfer(voucher: Voucher)
        @TLAName("VTPAbort") case providerAbort(voucher: Voucher)
        @TLAName("SHPrepare") case sourcePrepare(sourceHolder: Participant)
        @TLAName("SHChooseToAbort") case sourceChooseToAbort(sourceHolder: Participant)
        @TLAName("SHRcvTransferMsg") case sourceReceivesTransfer(sourceHolder: Participant)
        @TLAName("SHRcvAbortMsg") case sourceReceivesAbort(sourceHolder: Participant)
        @TLAName("DHPrepare") case destinationPrepare(destinationHolder: Participant)
        @TLAName("DHChooseToAbort") case destinationChooseToAbort(destinationHolder: Participant)
        @TLAName("DHRcvTransferMsg") case destinationReceivesTransfer(destinationHolder: Participant)
        @TLAName("DHRcvAbortMsg") case destinationReceivesAbort(destinationHolder: Participant)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "VoucherTransfer") { (scope: SpecificationScope, config: Configuration.Fields) in
            let vouchers = config.vouchers
            let sourceHolders = config.sourceHolders
            let destinationHolders = config.destinationHolders
            let participants = sourceHolders.union(destinationHolders)
            let state = State.initially(in: scope,
                voucherStatus: .value(FormalDictionary<Voucher, VoucherStatus>.mapping(over: vouchers) { _ in VoucherStatus.valid }),
                lifecyclePhase: .value(FormalDictionary<Voucher, LifecyclePhase>.mapping(over: vouchers) { _ in LifecyclePhase.working }),
                sourceHolderState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: sourceHolders) { _ in ParticipantPhase.holding }),
                destinationHolderState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: destinationHolders) { _ in ParticipantPhase.waiting }),
                preparedParticipants: .value(FormalSet<Participant>()),
                messages: .value(FormalSet<Message>()))
            let transferMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.transfer)))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort)))

            let allVouchersAreValid = Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid)).contains(state.voucherStatus)
            let allLifecyclesAreWorking = Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working)).contains(state.lifecyclePhase)

            Do(Action.Label.providerRecordsPreparedPair, over: participants, participants) { sourceHolder, destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.messages.contains(Message.first(SourcePrepared.expression(type: MessageKind.prepared, vsh: sourceHolder))))
                Guard(state.messages.contains(Message.second(OtherMessage.first(DestinationPrepared.expression(type: MessageKind.prepared, vdh: destinationHolder)))))
                state.preparedParticipants.insert(sourceHolder)
                state.preparedParticipants.insert(destinationHolder)
            }

            Do(Action.Label.providerTransfer, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == VoucherStatus.valid)
                Guard(state.lifecyclePhase[voucher] == LifecyclePhase.working)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.preparedParticipants == participants)
                state.transactionProviderState.set(ProviderPhase.done)
                state.messages.insert(transferMessage)
            }

            Do(Action.Label.providerAbort, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == VoucherStatus.valid)
                Guard(state.lifecyclePhase[voucher] == LifecyclePhase.working)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                state.transactionProviderState.set(ProviderPhase.done)
                state.messages.insert(abortMessage)
            }

            Do(Action.Label.sourcePrepare, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == ParticipantPhase.holding)
                state.sourceHolderState[sourceHolder].set(ParticipantPhase.prepared)
                state.messages.insert(Message.first(SourcePrepared.expression(type: MessageKind.prepared, vsh: sourceHolder)))
            }

            Do(Action.Label.sourceChooseToAbort, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == ParticipantPhase.holding)
                state.sourceHolderState[sourceHolder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.sourceReceivesTransfer, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == ParticipantPhase.holding)
                Guard(state.messages.contains(transferMessage))
                state.sourceHolderState[sourceHolder].set(ParticipantPhase.transferred)
            }

            Do(Action.Label.sourceReceivesAbort, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == ParticipantPhase.holding)
                Guard(state.messages.contains(abortMessage))
                state.sourceHolderState[sourceHolder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.destinationPrepare, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == ParticipantPhase.waiting)
                state.destinationHolderState[destinationHolder].set(ParticipantPhase.prepared)
                state.messages.insert(Message.second(OtherMessage.first(DestinationPrepared.expression(type: MessageKind.prepared, vdh: destinationHolder))))
            }

            Do(Action.Label.destinationChooseToAbort, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == ParticipantPhase.waiting)
                state.destinationHolderState[destinationHolder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.destinationReceivesTransfer, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == ParticipantPhase.waiting)
                Guard(state.messages.contains(transferMessage))
                state.destinationHolderState[destinationHolder].set(ParticipantPhase.holding)
            }

            Do(Action.Label.destinationReceivesAbort, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == ParticipantPhase.waiting)
                Guard(state.messages.contains(abortMessage))
                state.destinationHolderState[destinationHolder].set(ParticipantPhase.aborted)
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid)).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working)).contains(state.lifecyclePhase)
                Functions(from: sourceHolders, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.holding, ParticipantPhase.prepared, ParticipantPhase.transferred, ParticipantPhase.aborted)).contains(state.sourceHolderState)
                Functions(from: destinationHolders, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.waiting, ParticipantPhase.prepared, ParticipantPhase.holding, ParticipantPhase.aborted)).contains(state.destinationHolderState)
                SetExpr<ProviderPhase>.literal(ProviderPhase.initial, ProviderPhase.done).contains(state.transactionProviderState)
                state.preparedParticipants.isSubset(of: participants)
                state.messages.allSatisfy { message in
                    message == transferMessage || message == abortMessage
                        || sourceHolders.contains { sourceHolder in message == Message.first(SourcePrepared.expression(type: MessageKind.prepared, vsh: sourceHolder)) }
                        || destinationHolders.contains { destinationHolder in message == Message.second(OtherMessage.first(DestinationPrepared.expression(type: MessageKind.prepared, vdh: destinationHolder))) }
                }
            }
            Invariant("VTPConsistent") {
                sourceHolders.allSatisfy { sh in
                    destinationHolders.allSatisfy { dh in
                        !(state.sourceHolderState[sh] == ParticipantPhase.transferred && state.destinationHolderState[dh] == ParticipantPhase.aborted)
                            && !(state.sourceHolderState[sh] == ParticipantPhase.aborted && state.destinationHolderState[dh] == ParticipantPhase.holding)
                    }
                }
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
