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
    package struct Configuration {
        @TLAName("V") package let vouchers: FormalSet<Voucher>
        @TLAName("SH") package let sourceHolders: FormalSet<Participant>
        @TLAName("DH") package let destinationHolders: FormalSet<Participant>
    }

    package struct State {
        @TLAName("vState") package var voucherStatus: FormalDictionary<Voucher, FormalString>
        @TLAName("vlcState") package var lifecyclePhase: FormalDictionary<Voucher, FormalString>
        @TLAName("shState") package var sourceHolderState: FormalDictionary<Participant, FormalString>
        @TLAName("dhState") package var destinationHolderState: FormalDictionary<Participant, FormalString>
        @TLAName("vtpState") package var transactionProviderState: FormalString = "init"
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
                voucherStatus: .value(FormalDictionary<Voucher, FormalString>.mapping(over: vouchers) { _ in "valid" }),
                lifecyclePhase: .value(FormalDictionary<Voucher, FormalString>.mapping(over: vouchers) { _ in "working" }),
                sourceHolderState: .value(FormalDictionary<Participant, FormalString>.mapping(over: sourceHolders) { _ in "holding" }),
                destinationHolderState: .value(FormalDictionary<Participant, FormalString>.mapping(over: destinationHolders) { _ in "waiting" }),
                preparedParticipants: .value(FormalSet<Participant>()),
                messages: .value(FormalSet<Message>()))
            let transferMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.transfer)))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort)))

            let allVouchersAreValid = Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid")).contains(state.voucherStatus)
            let allLifecyclesAreWorking = Functions(from: vouchers, to: SetExpr<FormalString>.literal("working")).contains(state.lifecyclePhase)

            Do(Action.Label.providerRecordsPreparedPair, over: participants, participants) { sourceHolder, destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.transactionProviderState == "init")
                Guard(state.messages.contains(Message.first(SourcePrepared.expression(type: MessageKind.prepared, vsh: sourceHolder))))
                Guard(state.messages.contains(Message.second(OtherMessage.first(DestinationPrepared.expression(type: MessageKind.prepared, vdh: destinationHolder)))))
                state.preparedParticipants.insert(sourceHolder)
                state.preparedParticipants.insert(destinationHolder)
            }

            Do(Action.Label.providerTransfer, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == "valid")
                Guard(state.lifecyclePhase[voucher] == "working")
                Guard(state.transactionProviderState == "init")
                Guard(state.preparedParticipants == participants)
                state.transactionProviderState.set("done")
                state.messages.insert(transferMessage)
            }

            Do(Action.Label.providerAbort, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == "valid")
                Guard(state.lifecyclePhase[voucher] == "working")
                Guard(state.transactionProviderState == "init")
                state.transactionProviderState.set("done")
                state.messages.insert(abortMessage)
            }

            Do(Action.Label.sourcePrepare, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == "holding")
                state.sourceHolderState[sourceHolder].set("prepared")
                state.messages.insert(Message.first(SourcePrepared.expression(type: MessageKind.prepared, vsh: sourceHolder)))
            }

            Do(Action.Label.sourceChooseToAbort, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == "holding")
                state.sourceHolderState[sourceHolder].set("aborted")
            }

            Do(Action.Label.sourceReceivesTransfer, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == "holding")
                Guard(state.messages.contains(transferMessage))
                state.sourceHolderState[sourceHolder].set("transferred")
            }

            Do(Action.Label.sourceReceivesAbort, over: sourceHolders) { sourceHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.sourceHolderState[sourceHolder] == "holding")
                Guard(state.messages.contains(abortMessage))
                state.sourceHolderState[sourceHolder].set("aborted")
            }

            Do(Action.Label.destinationPrepare, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == "waiting")
                state.destinationHolderState[destinationHolder].set("prepared")
                state.messages.insert(Message.second(OtherMessage.first(DestinationPrepared.expression(type: MessageKind.prepared, vdh: destinationHolder))))
            }

            Do(Action.Label.destinationChooseToAbort, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == "waiting")
                state.destinationHolderState[destinationHolder].set("aborted")
            }

            Do(Action.Label.destinationReceivesTransfer, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == "waiting")
                Guard(state.messages.contains(transferMessage))
                state.destinationHolderState[destinationHolder].set("holding")
            }

            Do(Action.Label.destinationReceivesAbort, over: destinationHolders) { destinationHolder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.destinationHolderState[destinationHolder] == "waiting")
                Guard(state.messages.contains(abortMessage))
                state.destinationHolderState[destinationHolder].set("aborted")
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid")).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<FormalString>.literal("working")).contains(state.lifecyclePhase)
                Functions(from: sourceHolders, to: SetExpr<FormalString>.literal("holding", "prepared", "transferred", "aborted")).contains(state.sourceHolderState)
                Functions(from: destinationHolders, to: SetExpr<FormalString>.literal("waiting", "prepared", "holding", "aborted")).contains(state.destinationHolderState)
                SetExpr<FormalString>.literal("init", "done").contains(state.transactionProviderState)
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
                        !(state.sourceHolderState[sh] == "transferred" && state.destinationHolderState[dh] == "aborted")
                            && !(state.sourceHolderState[sh] == "aborted" && state.destinationHolderState[dh] == "holding")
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
