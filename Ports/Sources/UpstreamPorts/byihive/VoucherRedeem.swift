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
    package enum VoucherStatus: String, CaseIterable, FormalCollectionElement {
        case redeemed, valid
    }

    package enum LifecyclePhase: String, CaseIterable, FormalCollectionElement {
        case done, working
    }

    package enum ParticipantPhase: String, CaseIterable, FormalCollectionElement {
        case aborted, holding, prepared, redeemed, waiting
    }

    package enum ProviderPhase: String, CaseIterable, FormalCollectionElement {
        case initial = "init"
        case done
    }

    package struct Configuration {
        @TLAName("V") package let vouchers: FormalSet<Voucher>
        @TLAName("H") package let holders: FormalSet<Participant>
        @TLAName("C") package let collectors: FormalSet<Participant>
    }

    package struct State {
        @TLAName("vState") package var voucherStatus: FormalDictionary<Voucher, VoucherStatus>
        @TLAName("vlcState") package var lifecyclePhase: FormalDictionary<Voucher, LifecyclePhase>
        @TLAName("hState") package var holderState: FormalDictionary<Participant, ParticipantPhase>
        @TLAName("cState") package var collectorState: FormalDictionary<Participant, ParticipantPhase>
        @TLAName("vtpState") package var transactionProviderState: ProviderPhase = ProviderPhase.initial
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
                voucherStatus: .value(FormalDictionary<Voucher, VoucherStatus>.mapping(over: vouchers) { _ in VoucherStatus.valid }),
                lifecyclePhase: .value(FormalDictionary<Voucher, LifecyclePhase>.mapping(over: vouchers) { _ in LifecyclePhase.working }),
                holderState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: holders) { _ in ParticipantPhase.holding }),
                collectorState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: collectors) { _ in ParticipantPhase.waiting }),
                preparedParticipants: .value(FormalSet<Participant>()),
                messages: .value(FormalSet<Message>()))
            let redeemMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.redeem)))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort)))

            let allVouchersAreValid = Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid)).contains(state.voucherStatus)
            let allLifecyclesAreWorking = Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working)).contains(state.lifecyclePhase)

            Do(Action.Label.providerRecordsPreparedPair, over: participants, participants) { holder, collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.messages.contains(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder))))
                Guard(state.messages.contains(Message.second(OtherMessage.first(CollectorPrepared.expression(type: MessageKind.prepared, vc: collector)))))
                state.preparedParticipants.insert(holder)
                state.preparedParticipants.insert(collector)
            }

            Do(Action.Label.providerRedeem, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == VoucherStatus.valid)
                Guard(state.lifecyclePhase[voucher] == LifecyclePhase.working)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.preparedParticipants == participants)
                state.transactionProviderState.set(ProviderPhase.done)
                state.voucherStatus[voucher].set(VoucherStatus.redeemed)
                state.lifecyclePhase[voucher].set(LifecyclePhase.done)
                state.messages.insert(redeemMessage)
            }

            Do(Action.Label.providerAbort, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == VoucherStatus.valid)
                Guard(state.lifecyclePhase[voucher] == LifecyclePhase.working)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                state.transactionProviderState.set(ProviderPhase.done)
                state.messages.insert(abortMessage)
            }

            Do(Action.Label.holderPrepare, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == ParticipantPhase.holding)
                state.holderState[holder].set(ParticipantPhase.prepared)
                state.messages.insert(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder)))
            }

            Do(Action.Label.holderChooseToAbort, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == ParticipantPhase.holding)
                state.holderState[holder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.holderReceivesRedeem, over: holders) { holder in
                Guard(Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid, VoucherStatus.redeemed)).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working, LifecyclePhase.done)).contains(state.lifecyclePhase))
                Guard(state.holderState[holder] == ParticipantPhase.holding)
                Guard(state.messages.contains(redeemMessage))
                state.holderState[holder].set(ParticipantPhase.redeemed)
            }

            Do(Action.Label.holderReceivesAbort, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == ParticipantPhase.holding)
                Guard(state.messages.contains(abortMessage))
                state.holderState[holder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.collectorPrepare, over: collectors) { collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.collectorState[collector] == ParticipantPhase.waiting)
                state.collectorState[collector].set(ParticipantPhase.prepared)
                state.messages.insert(Message.second(OtherMessage.first(CollectorPrepared.expression(type: MessageKind.prepared, vc: collector))))
            }

            Do(Action.Label.collectorChooseToAbort, over: collectors) { collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.collectorState[collector] == ParticipantPhase.waiting)
                state.collectorState[collector].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.collectorReceivesRedeem, over: collectors) { collector in
                Guard(Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid, VoucherStatus.redeemed)).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working, LifecyclePhase.done)).contains(state.lifecyclePhase))
                Guard(state.collectorState[collector] == ParticipantPhase.waiting)
                Guard(state.messages.contains(redeemMessage))
                state.collectorState[collector].set(ParticipantPhase.redeemed)
            }

            Do(Action.Label.collectorReceivesAbort, over: collectors) { collector in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.collectorState[collector] == ParticipantPhase.waiting)
                Guard(state.messages.contains(abortMessage))
                state.collectorState[collector].set(ParticipantPhase.aborted)
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid, VoucherStatus.redeemed)).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working, LifecyclePhase.done)).contains(state.lifecyclePhase)
                Functions(from: holders, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.holding, ParticipantPhase.prepared, ParticipantPhase.redeemed, ParticipantPhase.aborted)).contains(state.holderState)
                Functions(from: collectors, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.waiting, ParticipantPhase.prepared, ParticipantPhase.redeemed, ParticipantPhase.aborted)).contains(state.collectorState)
                SetExpr<ProviderPhase>.literal(ProviderPhase.initial, ProviderPhase.done).contains(state.transactionProviderState)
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
                        !(state.holderState[h] == ParticipantPhase.redeemed && state.collectorState[c] == ParticipantPhase.aborted)
                            && !(state.holderState[h] == ParticipantPhase.aborted && state.collectorState[c] == ParticipantPhase.redeemed)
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
