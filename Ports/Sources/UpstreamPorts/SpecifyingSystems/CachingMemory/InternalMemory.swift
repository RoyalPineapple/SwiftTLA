// The memory handles a request, performs the operation, and returns a response.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/CachingMemory/InternalMemory.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum InternalMemoryModel {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case p1, p2, a1, a2, a3, v1, v2, noVal = "NoVal"
        package static var defaultValue: Self { .p1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum OperationKind: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case read = "Rd", write = "Wr"
        package static var defaultValue: Self { .read }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package struct Read: Hashable, Sendable, FormalCollectionElement {
        package let op: OperationKind
        package let adr: Atom
    }
    package struct Write: Hashable, Sendable, FormalCollectionElement {
        package let op: OperationKind
        package let adr: Atom
        package let val: Atom
    }
    package typealias Request = OneOf<Read, Write>
    package typealias Message = OneOf<Request, Atom>
    package struct Configuration {
        @TLAName("Proc") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.p1, Atom.p2]))) package let processes: FormalSet<Atom>
        @TLAName("Adr") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.a1, Atom.a2, Atom.a3]))) package let addresses: FormalSet<Atom>
        @TLAName("Val") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.v1, Atom.v2]))) package let values: FormalSet<Atom>
        @TLAName("NoVal_1") @TLADomain(FormalSet<Atom>([Atom.noVal])) package let noValue: Atom
    }

    package struct State {
        @TLAName("mem") package var memory: FormalDictionary<Atom, Atom>
        @TLAName("ctl") package var requestPhase: FormalDictionary<Atom, FormalString>
        @TLAName("buf") package var messageBuffer: FormalDictionary<Atom, Message>
        @TLAName("memInt") package var memoryInterface: Pair<Atom, Message>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Req") case acceptRequest(p: Atom)
        @TLAName("Do") case serviceRequest(p: Atom)
        @TLAName("Rsp") case sendReply(p: Atom)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCInternalMemory") { (scope: SpecificationScope, config: Configuration.Fields) in
            let processes = config.processes
            let addresses = config.addresses
            let values = config.values
            let noValue = config.noValue
            let reads = addresses.mapping { a in Request.first(Read.expression(op: OperationKind.read, adr: a)) }
            let writes = addresses.flatMapping { a in values.mapping { v in Request.second(Write.expression(op: OperationKind.write, adr: a, val: v)) } }
            let writeMessages = writes.mapping { r in Message.first(r) }
            let requestMessages = reads.union(writes).mapping { r in Message.first(r) }
            let replyValues = values.inserting(noValue).mapping { v in Message.second(v) }
            let firstProcess = Select(from: processes) { _ in true }
            let state = State.initially(in: scope,
                memory: .oneOf(Functions(from: addresses, to: values)),
                requestPhase: .value(FormalDictionary<Atom, FormalString>.mapping(over: processes) { _ in "rdy" }),
                messageBuffer: .value(FormalDictionary<Atom, Message>.mapping(over: processes) { _ in Message.second(noValue) }),
                memoryInterface: .value(Pair<Atom, Message>.literal(firstProcess, Message.second(noValue))))

            Do(Action.Label.acceptRequest, over: processes) { p in
                Guard(state.requestPhase[p] == "rdy")
                With(requestMessages) { request in
                    state.memoryInterface.set(Pair<Atom, Message>.literal(p, request))
                    state.messageBuffer[p].set(request)
                    state.requestPhase[p].set("busy")
                }
            }
            let serviceRequest = Do(Action.Label.serviceRequest, over: processes) { p in
                Guard(state.requestPhase[p] == "busy")
                let isWrite = writeMessages.contains(state.messageBuffer[p])
                let reply = If(isWrite, then: Message.second(noValue),
                    else: Message.second(state.memory[state.messageBuffer[p].assuming(Read.self).adr]))
                state.memory.set(If(isWrite,
                    then: state.memory.updating(state.messageBuffer[p].assuming(Write.self).adr, to: state.messageBuffer[p].assuming(Write.self).val),
                    else: state.memory))
                state.messageBuffer[p].set(reply)
                state.requestPhase[p].set("done")
            }
            let sendReply = Do(Action.Label.sendReply, over: processes) { p in
                Guard(state.requestPhase[p] == "done")
                state.memoryInterface.set(Pair<Atom, Message>.literal(p, state.messageBuffer[p]))
                state.requestPhase[p].set("rdy")
            }
            WeakFairness(eachOf: [serviceRequest, sendReply])
            Invariant("TypeInvariant") {
                state.memory.keys == addresses && addresses.allSatisfy { a in values.contains(state.memory[a]) }
                    && state.requestPhase.keys == processes && state.messageBuffer.keys == processes
                    && processes.allSatisfy { p in Set<FormalString>(["rdy","busy","done"]).contains(state.requestPhase[p])
                        && requestMessages.union(replyValues).contains(state.messageBuffer[p])
                    }
            }
            Temporal("LivenessProperty", forEach: processes) { p in .leadsTo(state.requestPhase[p] == "busy", state.requestPhase[p] == "rdy") }
            Temporal("Liveness", forEach: processes) { p in .all([
                .leadsTo(state.requestPhase[p] == "busy", state.requestPhase[p] != "busy"),
                .leadsTo(state.requestPhase[p] == "done", state.requestPhase[p] != "done")
            ]) }
            // ISpec has no fairness clauses. LISpec adds one grouped obligation per processor.
            let ISpec = FairnessProfile(excluding: [Action.Label.serviceRequest, Action.Label.sendReply])
            ISpec
        }
    }
}

package enum InternalMemoryChecks {
    package typealias Run = InternalMemoryModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(processes: [.p1, .p2], addresses: [.a1, .a2, .a3], values: [.v1, .v2], noValue: .noVal),
                     checking: [.TypeInvariant],
                     fairness: .ISpec)
        }
    }

    package static var live: Run {
        get throws {
            try .run("Live",
                     configuration: .init(processes: [.p1, .p2], addresses: [.a1, .a2, .a3], values: [.v1, .v2], noValue: .noVal),
                     checking: [.LivenessProperty, .Liveness])
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, live] } }
}
