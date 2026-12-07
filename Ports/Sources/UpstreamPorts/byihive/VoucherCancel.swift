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
    package enum VoucherStatus: String, CaseIterable, FormalCollectionElement {
        case cancelled, valid
    }

    package enum LifecyclePhase: String, CaseIterable, FormalCollectionElement {
        case done, working
    }

    package enum ParticipantPhase: String, CaseIterable, FormalCollectionElement {
        case aborted, cancelled, holding, prepared, waiting
    }

    package enum ProviderPhase: String, CaseIterable, FormalCollectionElement {
        case initial = "init"
        case done
    }

    package struct Configuration {
        @TLAName("V") package let vouchers: FormalSet<Voucher>
        @TLAName("H") package let holders: FormalSet<Participant>
        @TLAName("I") package let issuers: FormalSet<Participant>
    }

    package struct State {
        @TLAName("vState") package var voucherStatus: FormalDictionary<Voucher, VoucherStatus>
        @TLAName("vlcState") package var lifecyclePhase: FormalDictionary<Voucher, LifecyclePhase>
        @TLAName("hState") package var holderState: FormalDictionary<Participant, ParticipantPhase>
        @TLAName("iState") package var issuerState: FormalDictionary<Participant, ParticipantPhase>
        @TLAName("vtpState") package var transactionProviderState: ProviderPhase = ProviderPhase.initial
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
                voucherStatus: .value(FormalDictionary<Voucher, VoucherStatus>.mapping(over: vouchers) { _ in VoucherStatus.valid }),
                lifecyclePhase: .value(FormalDictionary<Voucher, LifecyclePhase>.mapping(over: vouchers) { _ in LifecyclePhase.working }),
                holderState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: holders) { _ in ParticipantPhase.holding }),
                issuerState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: issuers) { _ in ParticipantPhase.waiting }),
                preparedParticipants: .value(FormalSet<Participant>()),
                messages: .value(FormalSet<Message>()))
            let cancelMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.cancel)))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort)))

            let allVouchersAreValid = Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid)).contains(state.voucherStatus)
            let allLifecyclesAreWorking = Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working)).contains(state.lifecyclePhase)

            Do(Action.Label.providerRecordsPreparedPair, over: participants, participants) { holder, issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.messages.contains(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder))))
                Guard(state.messages.contains(Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer)))))
                state.preparedParticipants.insert(holder)
                state.preparedParticipants.insert(issuer)
            }

            Do(Action.Label.providerCancel, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == VoucherStatus.valid)
                Guard(state.lifecyclePhase[voucher] == LifecyclePhase.working)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.preparedParticipants == participants)
                state.transactionProviderState.set(ProviderPhase.done)
                state.voucherStatus[voucher].set(VoucherStatus.cancelled)
                state.lifecyclePhase[voucher].set(LifecyclePhase.done)
                state.messages.insert(cancelMessage)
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

            Do(Action.Label.holderReceivesCancel, over: holders) { holder in
                Guard(Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid, VoucherStatus.cancelled)).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working, LifecyclePhase.done)).contains(state.lifecyclePhase))
                Guard(state.holderState[holder] == ParticipantPhase.holding)
                Guard(state.messages.contains(cancelMessage))
                state.holderState[holder].set(ParticipantPhase.cancelled)
            }

            Do(Action.Label.holderReceivesAbort, over: holders) { holder in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.holderState[holder] == ParticipantPhase.holding)
                Guard(state.messages.contains(abortMessage))
                state.holderState[holder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.issuerPrepare, over: issuers) { issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                state.issuerState[issuer].set(ParticipantPhase.prepared)
                state.messages.insert(Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer))))
            }

            Do(Action.Label.issuerChooseToAbort, over: issuers) { issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                state.issuerState[issuer].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.issuerReceivesCancel, over: issuers) { issuer in
                Guard(Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid, VoucherStatus.cancelled)).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working, LifecyclePhase.done)).contains(state.lifecyclePhase))
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                Guard(state.messages.contains(cancelMessage))
                state.issuerState[issuer].set(ParticipantPhase.cancelled)
            }

            Do(Action.Label.issuerReceivesAbort, over: issuers) { issuer in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                Guard(state.messages.contains(abortMessage))
                state.issuerState[issuer].set(ParticipantPhase.aborted)
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.valid, VoucherStatus.cancelled)).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.working, LifecyclePhase.done)).contains(state.lifecyclePhase)
                Functions(from: holders, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.holding, ParticipantPhase.prepared, ParticipantPhase.cancelled, ParticipantPhase.aborted)).contains(state.holderState)
                Functions(from: issuers, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.waiting, ParticipantPhase.prepared, ParticipantPhase.cancelled, ParticipantPhase.aborted)).contains(state.issuerState)
                SetExpr<ProviderPhase>.literal(ProviderPhase.initial, ProviderPhase.done).contains(state.transactionProviderState)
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
                        !(state.holderState[h] == ParticipantPhase.cancelled && state.issuerState[i] == ParticipantPhase.aborted)
                            && !(state.holderState[h] == ParticipantPhase.aborted && state.issuerState[i] == ParticipantPhase.cancelled)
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
