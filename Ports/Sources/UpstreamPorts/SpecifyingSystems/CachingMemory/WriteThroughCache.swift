// The cache queues misses and writes, and refines the internal memory's request and reply protocol.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/CachingMemory/MCWriteThroughCache.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum WriteThroughCacheModel {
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
        @TLAName("QLen") @TLADomain(IntRange(1, through: 1)) package let queueLimit: Int
        @TLAName("Proc") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.p1, Atom.p2]))) package let processes: FormalSet<Atom>
        @TLAName("Adr") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.a1, Atom.a2, Atom.a3]))) package let addresses: FormalSet<Atom>
        @TLAName("Val") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.v1, Atom.v2]))) package let values: FormalSet<Atom>
        @TLAName("NoVal_1") @TLADomain(FormalSet<Atom>([Atom.noVal])) package let noValue: Atom
    }

    package struct State {
        @TLAName("wmem") package var memory: FormalDictionary<Atom, Atom>
        @TLAName("ctl") package var phase: FormalDictionary<Atom, FormalString>
        @TLAName("buf") package var buffer: FormalDictionary<Atom, Message>
        package var cache: FormalDictionary<Atom, FormalDictionary<Atom, Atom>>
        @TLAName("memQ") package var queue: [Pair<Atom, Request>]
        @TLAName("memInt") package var memoryInterface: Pair<Atom, Message>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Req") case request(p: Atom)
        @TLAName("RdMiss") case miss(p: Atom)
        @TLAName("DoRd") case read(p: Atom)
        @TLAName("DoWr") case write(p: Atom)
        @TLAName("MemQWr") case flush
        @TLAName("MemQRd") case fill
        @TLAName("Evict") case evict(p: Atom, a: Atom)
        @TLAName("Rsp") case respond(p: Atom)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCWriteThroughCache") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .sequences)
            let queueLimit = config.queueLimit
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
                phase: .value(FormalDictionary<Atom, FormalString>.mapping(over: processes) { _ in "rdy" }),
                buffer: .value(FormalDictionary<Atom, Message>.mapping(over: processes) { _ in Message.second(noValue) }),
                cache: .value(FormalDictionary<Atom, FormalDictionary<Atom, Atom>>.mapping(over: processes) { _ in
                FormalDictionary<Atom, Atom>.mapping(over: addresses) { _ in noValue }
            }),
                queue: .value([Pair<Atom, Request>]()),
                memoryInterface: .value(Pair<Atom, Message>.literal(firstProcess, Message.second(noValue))))
            // Applying the queued writes in order leaves the last write at each address.
            let omem = FormalDictionary<Atom, Atom>.mapping(over: addresses) { address in
                let writesToAddress = IntRange(1, through: state.queue.count).filter { index in
                    writes.contains(state.queue[index].second())
                        && state.queue[index].second().assuming(Write.self).adr == address
                }
                let lastWrite = Select(from: writesToAddress) { index in
                    writesToAddress.allSatisfy { other in other <= index }
                }
                return If(writesToAddress.isEmpty, then: state.memory[address],
                    else: state.queue[lastWrite].second().assuming(Write.self).val)
            }
            let octl = FormalDictionary<Atom, FormalString>.mapping(over: processes) { p in If(state.phase[p] == "waiting", then: "busy", else: state.phase[p]) }

            Do(Action.Label.request, over: processes) { p in
                Guard(state.phase[p] == "rdy")
                With(requestMessages) { request in
                    state.memoryInterface.set(Pair<Atom, Message>.literal(p, request))
                    state.buffer[p].set(request)
                    state.phase[p].set("busy")
                }
            }
            Do(Action.Label.miss, over: processes) { p in
                Guard(state.phase[p] == "busy" && !writeMessages.contains(state.buffer[p]))
                let address = state.buffer[p].assuming(Read.self).adr
                Guard(state.cache[p][address] == noValue && state.queue.count < queueLimit)
                state.queue.append(Pair<Atom, Request>.literal(p, Request.first(state.buffer[p].assuming(Read.self))))
                state.phase[p].set("waiting")
            }
            Do(Action.Label.read, over: processes) { p in
                Guard((state.phase[p] == "busy" || state.phase[p] == "waiting") && !writeMessages.contains(state.buffer[p]))
                let cached = state.cache[p][state.buffer[p].assuming(Read.self).adr]
                Guard(cached != noValue)
                state.buffer[p].set(Message.second(cached))
                state.phase[p].set("done")
            }
            Do(Action.Label.write, over: processes) { p in
                Guard(state.phase[p] == "busy" && writeMessages.contains(state.buffer[p]) && state.queue.count < queueLimit)
                let r = state.buffer[p].assuming(Write.self)
                state.cache.set(FormalDictionary<Atom, FormalDictionary<Atom, Atom>>.mapping(over: processes) { q in
                    If(p == q || state.cache[q][r.adr] != noValue, then: state.cache[q].updating(r.adr, to: r.val), else: state.cache[q])
                })
                state.queue.append(Pair<Atom, Request>.literal(p, Request.second(r)))
                state.buffer[p].set(Message.second(noValue))
                state.phase[p].set("done")
            }
            Do(Action.Label.flush) {
                Guard(!state.queue.isEmpty && writes.contains(state.queue.head().second()))
                let r = state.queue.head().second().assuming(Write.self)
                state.memory[r.adr].set(r.val)
                state.queue.set(state.queue.tail())
            }
            Do(Action.Label.fill) {
                Guard(!state.queue.isEmpty && !writes.contains(state.queue.head().second()))
                let p = state.queue.head().first()
                let a = state.queue.head().second().assuming(Read.self).adr
                state.cache[p][a].set(omem[a])
                state.queue.set(state.queue.tail())
            }
            Do(Action.Label.evict, over: processes, addresses) { p, a in
                Guard(state.phase[p] != "waiting" || state.buffer[p].assuming(Read.self).adr != a)
                state.cache[p][a].set(noValue)
            }
            Do(Action.Label.respond, over: processes) { p in
                Guard(state.phase[p] == "done")
                state.memoryInterface.set(Pair<Atom, Message>.literal(p, state.buffer[p]))
                state.phase[p].set("rdy")
            }
            let bufferOK = state.buffer.keys == processes && processes.allSatisfy { p in requestMessages.union(replyValues).contains(state.buffer[p]) }
            Invariant("TypeInvariant") {
                state.memory.keys == addresses && addresses.allSatisfy { a in values.contains(state.memory[a]) }
                    && state.phase.keys == processes && state.cache.keys == processes && bufferOK
                    && processes.allSatisfy { p in Set<FormalString>(["rdy","busy","waiting","done"]).contains(state.phase[p])
                        && state.cache[p].keys == addresses && addresses.allSatisfy { a in values.inserting(noValue).contains(state.cache[p][a]) } }
                    && IntRange(1, through: state.queue.count).allSatisfy { i in processes.contains(state.queue[i].first()) && reads.union(writes).contains(state.queue[i].second()) }
            }
            Invariant("Coherence") {
                processes.allSatisfy { p in processes.allSatisfy { q in addresses.allSatisfy { a in
                    state.cache[p][a] == noValue || state.cache[q][a] == noValue || state.cache[p][a] == state.cache[q][a]
                } } }
            }
            Invariant("LM_Inner_TypeInvariant") {
                Functions(from: addresses, to: values).contains(omem)
                    && octl.keys == processes && bufferOK
                    && processes.allSatisfy { p in Set<FormalString>(["rdy","busy","done"]).contains(octl[p]) }
            }
            let inner = Instance(of: InternalMemoryModel.Machine.self) {
                Bind(\.processes, projecting: processes)
                Bind(\.addresses, projecting: addresses)
                Bind(\.values, projecting: values)
                Bind(\.noValue, projecting: noValue)
            }
            Refinement("LM_Inner_ISpec", instance: inner, behavior: .initialAndNext) {
                Map(\.memory, projecting: omem)
                Map(\.requestPhase, projecting: octl)
                Map(\.messageBuffer, projecting: state.buffer)
                Map(\.memoryInterface, projecting: state.memoryInterface)
            }
        }
    }
}

package enum WriteThroughCacheChecks {
    package typealias Run = WriteThroughCacheModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(queueLimit: 1, processes: [.p1, .p2], addresses: [.a1], values: [.v1, .v2], noValue: .noVal),
                     checking: [.TypeInvariant, .Coherence, .LM_Inner_TypeInvariant, .LM_Inner_ISpec])
        }
    }
}
