// A holder and a collector exchange messages to redeem a voucher.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byihive/VoucherRedeem.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum VoucherRedeemModel {
    package enum Voucher: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case v1, v2, v3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .v1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Participant: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case holder1, holder2, holder3, collector1, collector2, collector3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .holder1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum MessageKind: String, CaseIterable, Sendable {
        case abort = "Abort"
        case prepared = "Prepared"
        case redeem = "Redeem"
    }

    package struct HolderPrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vh: Participant
    }
    package struct CollectorPrepared: Hashable, Sendable {
        package let type: MessageKind
        package let vc: Participant
    }
    package struct Broadcast: Hashable, Sendable { package let type: MessageKind }
    package typealias OtherMessage = OneOf<CollectorPrepared, Broadcast>
    package typealias Message = OneOf<HolderPrepared, OtherMessage>
    package struct Configuration {
        @TLAName("V") package let vouchers: FormalSet<Voucher>
        @TLAName("H") package let holders: FormalSet<Participant>
        @TLAName("C") package let collectors: FormalSet<Participant>
    }

    package struct State {
        @TLAName("vState") package var voucherStatus: FormalDictionary<Voucher, FormalString>
        @TLAName("vlcState") package var lifecyclePhase: FormalDictionary<Voucher, FormalString>
        @TLAName("hState") package var holderState: FormalDictionary<Participant, FormalString>
        @TLAName("cState") package var collectorState: FormalDictionary<Participant, FormalString>
        @TLAName("vtpState") package var transactionProviderState: FormalString = "init"
        @TLAName("vtpRPrepared") package var preparedParticipants: FormalSet<Participant>
        @TLAName("msgs") package var messages: FormalSet<Message>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("VTPRcvPrepared") case providerRecordsPreparedPair(holder: Participant, collector: Participant)
        @TLAName("VTPRedeem") case providerRedeem(voucher: Voucher)
        @TLAName("VTPAbort") case providerAbort(voucher: Voucher)
        @TLAName("HPrepare") case holderPrepare(holder: Participant)
        @TLAName("HChooseToAbort") case holderChooseToAbort(holder: Participant)
        @TLAName("HRcvRedeemMsg") case holderReceivesRedeem(holder: Participant)
        @TLAName("HRcvAbortMsg") case holderReceivesAbort(holder: Participant)
        @TLAName("CPrepare") case collectorPrepare(collector: Participant)
        @TLAName("CChooseToAbort") case collectorChooseToAbort(collector: Participant)
        @TLAName("CRcvRedeemMsg") case collectorReceivesRedeem(collector: Participant)
        @TLAName("CRcvAbortMsg") case collectorReceivesAbort(collector: Participant)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "VoucherRedeem") { (scope: SpecificationScope, config: Configuration.Fields) in
            let vouchers = config.vouchers
            let holders = config.holders
            let collectors = config.collectors
            let participants = holders.union(collectors)
            let state = State.initially(in: scope,
                voucherStatus: .value(FormalDictionary<Voucher, FormalString>.mapping(over: vouchers) { _ in "valid" }),
                lifecyclePhase: .value(FormalDictionary<Voucher, FormalString>.mapping(over: vouchers) { _ in "working" }),
                holderState: .value(FormalDictionary<Participant, FormalString>.mapping(over: holders) { _ in "holding" }),
                collectorState: .value(FormalDictionary<Participant, FormalString>.mapping(over: collectors) { _ in "waiting" }),
                preparedParticipants: .value(FormalSet<Participant>()),
                messages: .value(FormalSet<Message>()))
            let redeemMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.redeem)))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort)))

            let allVouchersAreValid = Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid")).contains(state.voucherStatus)
            let allLifecyclesAreWorking = Functions(from: vouchers, to: SetExpr<FormalString>.literal("working")).contains(state.lifecyclePhase)

            Do(Action.Label.providerRecordsPreparedPair, over: participants, participants) { holder, collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.transactionProviderState == "init")
                Guard(state.messages.contains(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder))))
                Guard(state.messages.contains(Message.second(OtherMessage.first(CollectorPrepared.expression(type: MessageKind.prepared, vc: collector)))))
                state.preparedParticipants.insert(holder)
                state.preparedParticipants.insert(collector)
            }

            Do(Action.Label.providerRedeem, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == "valid")
                Guard(state.lifecyclePhase[voucher] == "working")
                Guard(state.transactionProviderState == "init")
                Guard(state.preparedParticipants == participants)
                state.transactionProviderState.set("done")
                state.voucherStatus[voucher].set("redeemed")
                state.lifecyclePhase[voucher].set("done")
                state.messages.insert(redeemMessage)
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

            Do(Action.Label.holderReceivesRedeem, over: holders) { holder in
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid", "redeemed")).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("working", "done")).contains(state.lifecyclePhase))
                Guard(state.holderState[holder] == "holding")
                Guard(state.messages.contains(redeemMessage))
                state.holderState[holder].set("redeemed")
            }

            Do(Action.Label.holderReceivesAbort, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == "holding")
                Guard(state.messages.contains(abortMessage))
                state.holderState[holder].set("aborted")
            }

            Do(Action.Label.collectorPrepare, over: collectors) { collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.collectorState[collector] == "waiting")
                state.collectorState[collector].set("prepared")
                state.messages.insert(Message.second(OtherMessage.first(CollectorPrepared.expression(type: MessageKind.prepared, vc: collector))))
            }

            Do(Action.Label.collectorChooseToAbort, over: collectors) { collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.collectorState[collector] == "waiting")
                state.collectorState[collector].set("aborted")
            }

            Do(Action.Label.collectorReceivesRedeem, over: collectors) { collector in
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid", "redeemed")).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<FormalString>.literal("working", "done")).contains(state.lifecyclePhase))
                Guard(state.collectorState[collector] == "waiting")
                Guard(state.messages.contains(redeemMessage))
                state.collectorState[collector].set("redeemed")
            }

            Do(Action.Label.collectorReceivesAbort, over: collectors) { collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.collectorState[collector] == "waiting")
                Guard(state.messages.contains(abortMessage))
                state.collectorState[collector].set("aborted")
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<FormalString>.literal("valid", "redeemed")).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<FormalString>.literal("working", "done")).contains(state.lifecyclePhase)
                Functions(from: holders, to: SetExpr<FormalString>.literal("holding", "prepared", "redeemed", "aborted")).contains(state.holderState)
                Functions(from: collectors, to: SetExpr<FormalString>.literal("waiting", "prepared", "redeemed", "aborted")).contains(state.collectorState)
                SetExpr<FormalString>.literal("init", "done").contains(state.transactionProviderState)
                state.preparedParticipants.isSubset(of: participants)
                state.messages.allSatisfy { message in
                    message == redeemMessage || message == abortMessage
                        || holders.contains { holder in message == Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder)) }
                        || collectors.contains { collector in message == Message.second(OtherMessage.first(CollectorPrepared.expression(type: MessageKind.prepared, vc: collector))) }
                }
            }
            Invariant("VTPConsistent") {
                holders.allSatisfy { h in
                    collectors.allSatisfy { c in
                        !(state.holderState[h] == "redeemed" && state.collectorState[c] == "aborted")
                            && !(state.holderState[h] == "aborted" && state.collectorState[c] == "redeemed")
                    }
                }
            }
        }
    }
}

package enum VoucherRedeemChecks {
    package typealias Run = VoucherRedeemModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], collectors: [.collector1, .collector2, .collector3]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)

    package static let singleVoucher = Run.run("SingleVoucher",
        configuration: .init(vouchers: [.v1], holders: [.holder1], collectors: [.collector1]),
        checking: [.VTPTypeOK, .VTPConsistent], deadlock: nil)
}
