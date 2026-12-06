// A provider and a voucher holder exchange messages to cancel a voucher.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/byihive/VoucherCancel.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum VoucherCancelModel {
    package enum Voucher: String, CaseIterable, FiniteTLAValueDomain {
        case v1, v2, v3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .v1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Participant: String, CaseIterable, FiniteTLAValueDomain {
        case holder1, holder2, holder3, issuer1, issuer2, issuer3
        package static let finiteValues = allCases
        package static var defaultValue: Self { .holder1 }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct HolderPrepared: Hashable, Sendable {
        package let type: String
        package let vh: Participant
    }
    package struct IssuerPrepared: Hashable, Sendable {
        package let type: String
        package let vi: Participant
    }
    package struct Broadcast: Hashable, Sendable { package let type: String }
    package typealias OtherMessage = OneOf<IssuerPrepared, Broadcast>
    package typealias Message = OneOf<HolderPrepared, OtherMessage>
    private enum Step: String, CaseIterable {
        case providerRecordsPreparedPair = "VTPRcvPrepared"
        case providerCancel = "VTPCancel"
        case providerAbort = "VTPAbort"
        case holderPrepare = "HPrepare"
        case holderChooseToAbort = "HChooseToAbort"
        case holderReceivesCancel = "HRcvCancelMsg"
        case holderReceivesAbort = "HRcvAbortMsg"
        case issuerPrepare = "IPrepare"
        case issuerChooseToAbort = "IChooseToAbort"
        case issuerReceivesCancel = "IRcvCancelMsg"
        case issuerReceivesAbort = "IRcvAbortMsg"
    }
    package static var spec: TLASpec {
        #spec("VoucherCancel") { scope in
            let vouchers = scope.parameter(tlaName: "V", as: Set<Voucher>.self, in: Subsets(of: Voucher.all.assuming(Set<Voucher>.self)))
            let holders = scope.parameter(tlaName: "H", as: Set<Participant>.self, in: Subsets(of: Participant.all.assuming(Set<Participant>.self)))
            let issuers = scope.parameter(tlaName: "I", as: Set<Participant>.self, in: Subsets(of: Participant.all.assuming(Set<Participant>.self)))
            let participants = holders.union(issuers)
            let voucherStatus = scope.sharedVar(tlaName: "vState", initial: Dictionary<Voucher, String>.mapping(over: vouchers) { _ in "valid" })
            let lifecyclePhase = scope.sharedVar(tlaName: "vlcState", initial: Dictionary<Voucher, String>.mapping(over: vouchers) { _ in "working" })
            let holderState = scope.sharedVar(tlaName: "hState", initial: Dictionary<Participant, String>.mapping(over: holders) { _ in "holding" })
            let issuerState = scope.sharedVar(tlaName: "iState", initial: Dictionary<Participant, String>.mapping(over: issuers) { _ in "waiting" })
            let transactionProviderState = scope.sharedVar(tlaName: "vtpState", initial: "init")
            let preparedParticipants = scope.sharedVar(tlaName: "vtpCPrepared", initial: Set<Participant>())
            let messages = scope.sharedVar(tlaName: "msgs", initial: Set<Message>())
            let cancelMessage: Message = Message.second(OtherMessage.second(Broadcast(type: "Cancel")))
            let abortMessage: Message = Message.second(OtherMessage.second(Broadcast(type: "Abort")))

            let allVouchersAreValid = Functions(from: vouchers, to: SetExpr<String>.literal("valid")).contains(voucherStatus)
            let allLifecyclesAreWorking = Functions(from: vouchers, to: SetExpr<String>.literal("working")).contains(lifecyclePhase)

            Do(Step.providerRecordsPreparedPair, over: participants, participants) { h, i in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(transactionProviderState == "init")
                Guard(messages.contains(Message.first(HolderPrepared.expression(type: "Prepared", vh: h))))
                Guard(messages.contains(Message.second(OtherMessage.first(IssuerPrepared.expression(type: "Prepared", vi: i)))))
                preparedParticipants.insert(h)
                preparedParticipants.insert(i)
            }

            Do(Step.providerCancel, over: vouchers) { v in
                Guard(voucherStatus[v] == "valid")
                Guard(lifecyclePhase[v] == "working")
                Guard(transactionProviderState == "init")
                Guard(preparedParticipants == participants)
                transactionProviderState.set("done")
                voucherStatus[v].set("cancelled")
                lifecyclePhase[v].set("done")
                messages.insert(cancelMessage)
            }

            Do(Step.providerAbort, over: vouchers) { v in
                Guard(voucherStatus[v] == "valid")
                Guard(lifecyclePhase[v] == "working")
                Guard(transactionProviderState == "init")
                transactionProviderState.set("done")
                messages.insert(abortMessage)
            }

            Do(Step.holderPrepare, over: holders) { h in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(holderState[h] == "holding")
                holderState[h].set("prepared")
                messages.insert(Message.first(HolderPrepared.expression(type: "Prepared", vh: h)))
            }

            Do(Step.holderChooseToAbort, over: holders) { h in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(holderState[h] == "holding")
                holderState[h].set("aborted")
            }

            Do(Step.holderReceivesCancel, over: holders) { h in
                Guard(Functions(from: vouchers, to: SetExpr<String>.literal("valid", "cancelled")).contains(voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<String>.literal("working", "done")).contains(lifecyclePhase))
                Guard(holderState[h] == "holding")
                Guard(messages.contains(cancelMessage))
                holderState[h].set("cancelled")
            }

            Do(Step.holderReceivesAbort, over: holders) { h in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(holderState[h] == "holding")
                Guard(messages.contains(abortMessage))
                holderState[h].set("aborted")
            }

            Do(Step.issuerPrepare, over: issuers) { i in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(issuerState[i] == "waiting")
                issuerState[i].set("prepared")
                messages.insert(Message.second(OtherMessage.first(IssuerPrepared.expression(type: "Prepared", vi: i))))
            }

            Do(Step.issuerChooseToAbort, over: issuers) { i in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(issuerState[i] == "waiting")
                issuerState[i].set("aborted")
            }

            Do(Step.issuerReceivesCancel, over: issuers) { i in
                Guard(Functions(from: vouchers, to: SetExpr<String>.literal("valid", "cancelled")).contains(voucherStatus))
                Guard(Functions(from: vouchers, to: SetExpr<String>.literal("working", "done")).contains(lifecyclePhase))
                Guard(issuerState[i] == "waiting")
                Guard(messages.contains(cancelMessage))
                issuerState[i].set("cancelled")
            }

            Do(Step.issuerReceivesAbort, over: issuers) { i in
                Guard(allVouchersAreValid)
                Guard(allLifecyclesAreWorking)
                Guard(issuerState[i] == "waiting")
                Guard(messages.contains(abortMessage))
                issuerState[i].set("aborted")
            }

            Invariant("VTPTypeOK") {
                Functions(from: vouchers, to: SetExpr<String>.literal("valid", "cancelled")).contains(voucherStatus)
                Functions(from: vouchers, to: SetExpr<String>.literal("working", "done")).contains(lifecyclePhase)
                Functions(from: holders, to: SetExpr<String>.literal("holding", "prepared", "cancelled", "aborted")).contains(holderState)
                Functions(from: issuers, to: SetExpr<String>.literal("waiting", "prepared", "cancelled", "aborted")).contains(issuerState)
                SetExpr<String>.literal("init", "done").contains(transactionProviderState)
                preparedParticipants.isSubset(of: participants)
                messages.allSatisfy { message in
                    message == cancelMessage || message == abortMessage
                        || holders.contains { holder in message == Message.first(HolderPrepared.expression(type: "Prepared", vh: holder)) }
                        || issuers.contains { issuer in message == Message.second(OtherMessage.first(IssuerPrepared.expression(type: "Prepared", vi: issuer))) }
                }
            }
            Invariant("VTPConsistent") {
                holders.allSatisfy { h in
                    issuers.allSatisfy { i in
                        !(holderState[h] == "cancelled" && issuerState[i] == "aborted")
                            && !(holderState[h] == "aborted" && issuerState[i] == "cancelled")
                    }
                }
            }
        }
    }
}

package enum VoucherCancelChecks {
    package typealias Run = VoucherCancelModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     configuration: .init(vouchers: [.v1, .v2, .v3], holders: [.holder1, .holder2, .holder3], issuers: [.issuer1, .issuer2, .issuer3]),
                     checking: [.VTPTypeOK, .VTPConsistent],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [published] } }
}
