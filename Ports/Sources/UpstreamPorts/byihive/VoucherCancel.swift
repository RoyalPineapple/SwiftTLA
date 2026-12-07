// A provider and a voucher holder exchange messages to cancel a voucher.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byihive/VoucherCancel.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum VoucherCancelModel {
    package enum Voucher: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case v1, v2, v3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .v1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Participant: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case holder1, holder2, holder3, issuer1, issuer2, issuer3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .holder1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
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
    package struct Configuration {
        @TLAName("V") package let vouchers: FormalSet<Voucher>
        @TLAName("H") package let holders: FormalSet<Participant>
        @TLAName("I") package let issuers: FormalSet<Participant>
    }

    package struct State {
        @TLAName("vState") package var voucherStatus: FormalDictionary<Voucher, FormalString>
        @TLAName("vlcState") package var lifecyclePhase: FormalDictionary<Voucher, FormalString>
        @TLAName("hState") package var holderState: FormalDictionary<Participant, FormalString>
        @TLAName("iState") package var issuerState: FormalDictionary<Participant, FormalString>
        @TLAName("vtpState") package var transactionProviderState: FormalString = "init"
        @TLAName("vtpCPrepared") package var preparedParticipants: FormalSet<Participant>
        @TLAName("msgs") package var messages: FormalSet<Message>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("VTPRcvPrepared") case providerRecordsPreparedPair(holder: Participant, issuer: Participant)
        @TLAName("VTPCancel") case providerCancel(voucher: Voucher)
        @TLAName("VTPAbort") case providerAbort(voucher: Voucher)
        @TLAName("HPrepare") case holderPrepare(holder: Participant)
        @TLAName("HChooseToAbort") case holderChooseToAbort(holder: Participant)
        @TLAName("HRcvCancelMsg") case holderReceivesCancel(holder: Participant)
        @TLAName("HRcvAbortMsg") case holderReceivesAbort(holder: Participant)
        @TLAName("IPrepare") case issuerPrepare(issuer: Participant)
        @TLAName("IChooseToAbort") case issuerChooseToAbort(issuer: Participant)
        @TLAName("IRcvCancelMsg") case issuerReceivesCancel(issuer: Participant)
        @TLAName("IRcvAbortMsg") case issuerReceivesAbort(issuer: Participant)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "VoucherCancel") { (scope: SpecificationScope, config: Configuration.Fields) in
            let vouchers = config.vouchers
            let holders = config.holders
            let issuers = config.issuers
            let participants = holders.union(issuers)
            let state = State.initially(in: scope,
                voucherStatus: .value(FormalDictionary<Voucher, FormalString>.mapping(over: vouchers) { _ in "valid" }),
                lifecyclePhase: .value(FormalDictionary<Voucher, FormalString>.mapping(over: vouchers) { _ in "working" }),
                holderState: .value(FormalDictionary<Participant, FormalString>.mapping(over: holders) { _ in "holding" }),
                issuerState: .value(FormalDictionary<Participant, FormalString>.mapping(over: issuers) { _ in "waiting" }),
                preparedParticipants: .value(FormalSet<Participant>()),
                messages: .value(FormalSet<Message>()))
            let cancelMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.cancel)))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort)))

            let allVouchersAreValid = Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid")).contains(state.voucherStatus)
            let allLifecyclesAreWorking = Functions(from: vouchers, to: SetExpr<FormalString>.literal("working")).contains(state.lifecyclePhase)

            Do(Action.Label.providerRecordsPreparedPair, over: participants, participants) { holder, issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.transactionProviderState == "init")
                Guard(state.messages.contains(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder))))
                Guard(state.messages.contains(Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer)))))
                state.preparedParticipants.insert(holder)
                state.preparedParticipants.insert(issuer)
            }

            Do(Action.Label.providerCancel, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == "valid")
                Guard(state.lifecyclePhase[voucher] == "working")
                Guard(state.transactionProviderState == "init")
                Guard(state.preparedParticipants == participants)
                state.transactionProviderState.set("done")
                state.voucherStatus[voucher].set("cancelled")
                state.lifecyclePhase[voucher].set("done")
                state.messages.insert(cancelMessage)
            }

            Do(Action.Label.providerAbort, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == "valid")
                Guard(state.lifecyclePhase[voucher] == "working")
                Guard(state.transactionProviderState == "init")
                state.transactionProviderState.set("done")
                state.messages.insert(abortMessage)
            }

            Do(Action.Label.holderPrepare, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == "holding")
                state.holderState[holder].set("prepared")
                state.messages.insert(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder)))
            }

            Do(Action.Label.holderChooseToAbort, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == "holding")
                state.holderState[holder].set("aborted")
            }

            Do(Action.Label.holderReceivesCancel, over: holders) { holder in
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid", "cancelled")).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("working", "done")).contains(state.lifecyclePhase))
                Guard(state.holderState[holder] == "holding")
                Guard(state.messages.contains(cancelMessage))
                state.holderState[holder].set("cancelled")
            }

            Do(Action.Label.holderReceivesAbort, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == "holding")
                Guard(state.messages.contains(abortMessage))
                state.holderState[holder].set("aborted")
            }

            Do(Action.Label.issuerPrepare, over: issuers) { issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.issuerState[issuer] == "waiting")
                state.issuerState[issuer].set("prepared")
                state.messages.insert(Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer))))
            }

            Do(Action.Label.issuerChooseToAbort, over: issuers) { issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.issuerState[issuer] == "waiting")
                state.issuerState[issuer].set("aborted")
            }

            Do(Action.Label.issuerReceivesCancel, over: issuers) { issuer in
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid", "cancelled")).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("working", "done")).contains(state.lifecyclePhase))
                Guard(state.issuerState[issuer] == "waiting")
                Guard(state.messages.contains(cancelMessage))
                state.issuerState[issuer].set("cancelled")
            }

            Do(Action.Label.issuerReceivesAbort, over: issuers) { issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.issuerState[issuer] == "waiting")
                Guard(state.messages.contains(abortMessage))
                state.issuerState[issuer].set("aborted")
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid", "cancelled")).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<FormalString>.literal("working", "done")).contains(state.lifecyclePhase)
                Functions(from: holders, to: SetExpr<FormalString>.literal("holding", "prepared", "cancelled", "aborted")).contains(state.holderState)
                Functions(from: issuers, to: SetExpr<FormalString>.literal("waiting", "prepared", "cancelled", "aborted")).contains(state.issuerState)
                SetExpr<FormalString>.literal("init", "done").contains(state.transactionProviderState)
                state.preparedParticipants.isSubset(of: participants)
                state.messages.allSatisfy { message in
                    message == cancelMessage || message == abortMessage
                        || holders.contains { holder in message == Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder)) }
                        || issuers.contains { issuer in message == Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer))) }
                }
            }
            Invariant("VTPConsistent") {
                holders.allSatisfy { h in
                    issuers.allSatisfy { i in
                        !(state.holderState[h] == "cancelled" && state.issuerState[i] == "aborted")
                            && !(state.holderState[h] == "aborted" && state.issuerState[i] == "cancelled")
                    }
                }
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
