// A voucher moves from its issuer to a holder through a prepare-and-complete exchange.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byihive/VoucherIssue.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum VoucherIssueModel {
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
        case issue = "Issue"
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
        case phantom, valid
    }

    package enum LifecyclePhase: String, CaseIterable, FormalCollectionElement {
        case initial = "init"
        case working
    }

    package enum ParticipantPhase: String, CaseIterable, FormalCollectionElement {
        case aborted, holding, issued, prepared, waiting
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
        @TLAName("vtpIPrepared") package var preparedParticipants: FormalSet<Participant>
        @TLAName("msgs") package var messages: FormalSet<Message>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("VTPRcvPrepared") case providerRecordsPreparedPair(holder: Participant, issuer: Participant)
        @TLAName("VTPIssue") case providerIssue(voucher: Voucher)
        @TLAName("VTPAbort") case providerAbort(voucher: Voucher)
        @TLAName("HPrepare") case holderPrepare(holder: Participant)
        @TLAName("HChooseToAbort") case holderChooseToAbort(holder: Participant)
        @TLAName("HRcvIssueMsg") case holderReceivesIssue(holder: Participant)
        @TLAName("HRcvAbortMsg") case holderReceivesAbort(holder: Participant)
        @TLAName("IPrepare") case issuerPrepare(issuer: Participant)
        @TLAName("IChooseToAbort") case issuerChooseToAbort(issuer: Participant)
        @TLAName("IRcvIssueMsg") case issuerReceivesIssue(issuer: Participant)
        @TLAName("IRcvAbortMsg") case issuerReceivesAbort(issuer: Participant)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "VoucherIssue") { (scope: SpecificationScope, config: Configuration.Fields) in
            let vouchers = config.vouchers
            let holders = config.holders
            let issuers = config.issuers
            let participants = holders.union(issuers)
            let state = State.initially(in: scope,
                voucherStatus: .value(FormalDictionary<Voucher, VoucherStatus>.mapping(over: vouchers) { _ in VoucherStatus.phantom }),
                lifecyclePhase: .value(FormalDictionary<Voucher, LifecyclePhase>.mapping(over: vouchers) { _ in LifecyclePhase.initial }),
                holderState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: holders) { _ in ParticipantPhase.waiting }),
                issuerState: .value(FormalDictionary<Participant, ParticipantPhase>.mapping(over: issuers) { _ in ParticipantPhase.waiting }),
                preparedParticipants: .value(FormalSet<Participant>()),
                messages: .value(FormalSet<Message>()))
            let issueMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.issue)))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: MessageKind.abort)))

            let allVouchersAreUnissued = Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.phantom)).contains(state.voucherStatus)
            let allLifecyclesAreInitial = Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.initial)).contains(state.lifecyclePhase)

            Do(Action.Label.providerRecordsPreparedPair, over: participants, participants) { holder, issuer in
                Guard(allVouchersAreUnissued)
                Guard(allLifecyclesAreInitial)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.messages.contains(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder))))
                Guard(state.messages.contains(Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer)))))
                state.preparedParticipants.insert(holder)
                state.preparedParticipants.insert(issuer)
            }

            Do(Action.Label.providerIssue, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == VoucherStatus.phantom)
                Guard(state.lifecyclePhase[voucher] == LifecyclePhase.initial)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                Guard(state.preparedParticipants == participants)
                state.transactionProviderState.set(ProviderPhase.done)
                state.voucherStatus[voucher].set(VoucherStatus.valid)
                state.lifecyclePhase[voucher].set(LifecyclePhase.working)
                state.messages.insert(issueMessage)
            }

            Do(Action.Label.providerAbort, over: vouchers) { voucher in
                Guard(state.voucherStatus[voucher] == VoucherStatus.phantom)
                Guard(state.lifecyclePhase[voucher] == LifecyclePhase.initial)
                Guard(state.transactionProviderState == ProviderPhase.initial)
                state.transactionProviderState.set(ProviderPhase.done)
                state.messages.insert(abortMessage)
            }

            Do(Action.Label.holderPrepare, over: holders) { holder in
                Guard(allVouchersAreUnissued)
                Guard(allLifecyclesAreInitial)
                Guard(state.holderState[holder] == ParticipantPhase.waiting)
                state.holderState[holder].set(ParticipantPhase.prepared)
                state.messages.insert(Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder)))
            }

            Do(Action.Label.holderChooseToAbort, over: holders) { holder in
                Guard(allVouchersAreUnissued)
                Guard(allLifecyclesAreInitial)
                Guard(state.holderState[holder] == ParticipantPhase.waiting)
                state.holderState[holder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.holderReceivesIssue, over: holders) { holder in
                Guard(Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.phantom, VoucherStatus.valid)).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.initial, LifecyclePhase.working)).contains(state.lifecyclePhase))
                Guard(state.holderState[holder] == ParticipantPhase.waiting)
                Guard(state.messages.contains(issueMessage))
                state.holderState[holder].set(ParticipantPhase.holding)
            }

            Do(Action.Label.holderReceivesAbort, over: holders) { holder in
                Guard(allVouchersAreUnissued)
                Guard(allLifecyclesAreInitial)
                Guard(state.holderState[holder] == ParticipantPhase.waiting)
                Guard(state.messages.contains(abortMessage))
                state.holderState[holder].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.issuerPrepare, over: issuers) { issuer in
                Guard(allVouchersAreUnissued)
                Guard(allLifecyclesAreInitial)
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                state.issuerState[issuer].set(ParticipantPhase.prepared)
                state.messages.insert(Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer))))
            }

            Do(Action.Label.issuerChooseToAbort, over: issuers) { issuer in
                Guard(allVouchersAreUnissued)
                Guard(allLifecyclesAreInitial)
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                state.issuerState[issuer].set(ParticipantPhase.aborted)
            }

            Do(Action.Label.issuerReceivesIssue, over: issuers) { issuer in
                Guard(Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.phantom, VoucherStatus.valid)).contains(state.voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.initial, LifecyclePhase.working)).contains(state.lifecyclePhase))
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                Guard(state.messages.contains(issueMessage))
                state.issuerState[issuer].set(ParticipantPhase.issued)
            }

            Do(Action.Label.issuerReceivesAbort, over: issuers) { issuer in
                Guard(allVouchersAreUnissued)
                Guard(allLifecyclesAreInitial)
                Guard(state.issuerState[issuer] == ParticipantPhase.waiting)
                Guard(state.messages.contains(abortMessage))
                state.issuerState[issuer].set(ParticipantPhase.aborted)
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<VoucherStatus>.literal(VoucherStatus.phantom, VoucherStatus.valid)).contains(state.voucherStatus)
                Functions(from: vouchers, to: SetExpr<LifecyclePhase>.literal(LifecyclePhase.initial, LifecyclePhase.working)).contains(state.lifecyclePhase)
                Functions(from: holders, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.waiting, ParticipantPhase.prepared, ParticipantPhase.holding, ParticipantPhase.aborted)).contains(state.holderState)
                Functions(from: issuers, to: SetExpr<ParticipantPhase>.literal(ParticipantPhase.waiting, ParticipantPhase.prepared, ParticipantPhase.issued, ParticipantPhase.aborted)).contains(state.issuerState)
                SetExpr<ProviderPhase>.literal(ProviderPhase.initial, ProviderPhase.done).contains(state.transactionProviderState)
                state.preparedParticipants.isSubset(of: participants)
                state.messages.allSatisfy { message in
                    message == issueMessage || message == abortMessage
                        || holders.contains { holder in message == Message.first(HolderPrepared.expression(type: MessageKind.prepared, vh: holder)) }
                        || issuers.contains { issuer in message == Message.second(OtherMessage.first(IssuerPrepared.expression(type: MessageKind.prepared, vi: issuer))) }
                }
            }
            Invariant("VTPConsistent") {
                holders.allSatisfy { h in
                    issuers.allSatisfy { i in
                        !(state.holderState[h] == ParticipantPhase.holding && state.issuerState[i] == ParticipantPhase.aborted)
                            && !(state.holderState[h] == ParticipantPhase.aborted && state.issuerState[i] == ParticipantPhase.issued)
                    }
                }
            }
            let lifeCycle = Instance(of: VoucherLifeCycleModel.Machine.self) {
                Bind(\.vouchers, projecting: vouchers)
            }
            Refinement("VSpec", instance: lifeCycle) {
                Map(\.voucherStatus, projecting: state.voucherStatus)
                Map(\.lifecyclePhase, projecting: state.lifecyclePhase)
            }
        }
    }
}

package enum VoucherIssueChecks {
    package typealias Run = VoucherIssueModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], issuers: [.issuer1, .issuer2, .issuer3]),
        checking: [.VTPTypeOK, .VTPConsistent, .VSpec], deadlock: nil)

    package static let singleVoucher = Run.run("SingleVoucher",
        configuration: .init(vouchers: [.v1], holders: [.holder1], issuers: [.issuer1]),
        checking: [.VTPTypeOK, .VTPConsistent, .VSpec], deadlock: nil)
}
