// The cache queues misses and writes, and refines the internal memory's request and reply protocol.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/CachingMemory/MCWriteThroughCache.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum WriteThroughCacheModel {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain {
        case p1, p2, a1, a2, a3, v1, v2, noVal = "NoVal"
        package static var defaultValue: Self { .p1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum OperationKind: String, CaseIterable, FiniteTLAValueDomain {
        case read = "Rd", write = "Wr"
        package static var defaultValue: Self { .read }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package struct Read: Hashable, Sendable {
        package let op: OperationKind
        package let adr: Atom
    }
    package struct Write: Hashable, Sendable {
        package let op: OperationKind
        package let adr: Atom
        package let val: Atom
    }
    package typealias Request = OneOf<Read, Write>
    package typealias Message = OneOf<Request, Atom>
    private enum Step: String, CaseIterable { case request = "Req", respond = "Rsp", miss = "RdMiss", read = "DoRd", write = "DoWr", flush = "MemQWr", fill = "MemQRd", evict = "Evict" }

    package static var spec: TLASpec {
        #spec("MCWriteThroughCache") { scope in
            Extends(.naturals, .sequences)
            let queueLimit = scope.parameter(tlaName: "QLen", as: Int.self, in: 1...1)
            let processes = scope.parameter(tlaName: "Proc", as: Set<Atom>.self, in: Subsets(of: Set<Atom>([Atom.p1, Atom.p2])))
            let addresses = scope.parameter(tlaName: "Adr", as: Set<Atom>.self, in: Subsets(of: Set<Atom>([Atom.a1, Atom.a2, Atom.a3])))
            let values = scope.parameter(tlaName: "Val", as: Set<Atom>.self, in: Subsets(of: Set<Atom>([Atom.v1, Atom.v2])))
            let noValue = scope.parameter(tlaName: "NoVal_1", as: Atom.self, in: Set<Atom>([Atom.noVal]))
            let reads = addresses.mapping { a in Request.first(Read.expression(op: OperationKind.read, adr: a)) }
            let writes = addresses.flatMapping { a in values.mapping { v in Request.second(Write.expression(op: OperationKind.write, adr: a, val: v)) } }
            let writeMessages = writes.mapping { r in Message.first(r) }
            let requestMessages = reads.union(writes).mapping { r in Message.first(r) }
            let replyValues = values.inserting(noValue).mapping { v in Message.second(v) }
            let memory = scope.sharedVar(tlaName: "wmem", initiallyIn: Functions(from: addresses, to: values))
            let phase = scope.sharedVar(tlaName: "ctl", initial: Dictionary<Atom, String>.mapping(over: processes) { _ in "rdy" })
            let buffer = scope.sharedVar(tlaName: "buf", initial: Dictionary<Atom, Message>.mapping(over: processes) { _ in Message.second(noValue) })
            let cache = scope.sharedVar(initial: Dictionary<Atom, [Atom: Atom]>.mapping(over: processes) { _ in
                Dictionary<Atom, Atom>.mapping(over: addresses) { _ in noValue }
            })
            let queue = scope.sharedVar(tlaName: "memQ", initial: [Pair<Atom, Request>]())
            // Applying the queued writes in order leaves the last write at each address.
            let omem = Dictionary<Atom, Atom>.mapping(over: addresses) { address in
                let writesToAddress = IntRange(1, through: queue.count).filter { index in
                    writes.contains(queue[index].second())
                        && queue[index].second().assuming(Write.self).adr == address
                }
                let lastWrite = Select(from: writesToAddress) { index in
                    writesToAddress.allSatisfy { other in other <= index }
                }
                return If(writesToAddress.isEmpty, then: memory[address],
                    else: queue[lastWrite].second().assuming(Write.self).val)
            }
            let octl = Dictionary<Atom, String>.mapping(over: processes) { p in If(phase[p] == "waiting", then: "busy", else: phase[p]) }
            let firstProcess = Select(from: processes) { _ in true }
            let memoryInterface = scope.sharedVar(tlaName: "memInt", initial: Pair<Atom, Message>.literal(firstProcess, Message.second(noValue)))

            Do(Step.request, over: processes) { p in
                Guard(phase[p] == "rdy")
                With(requestMessages) { request in
                    memoryInterface.set(Pair<Atom, Message>.literal(p, request))
                    buffer[p].set(request)
                    phase[p].set("busy")
                }
            }
            Do(Step.miss, over: processes) { p in
                Guard(phase[p] == "busy" && !writeMessages.contains(buffer[p]))
                let address = buffer[p].assuming(Read.self).adr
                Guard(cache[p][address] == noValue && queue.count < queueLimit)
                queue.append(Pair<Atom, Request>.literal(p, Request.first(buffer[p].assuming(Read.self))))
                phase[p].set("waiting")
            }
            Do(Step.read, over: processes) { p in
                Guard((phase[p] == "busy" || phase[p] == "waiting") && !writeMessages.contains(buffer[p]))
                let cached = cache[p][buffer[p].assuming(Read.self).adr]
                Guard(cached != noValue)
                buffer[p].set(Message.second(cached))
                phase[p].set("done")
            }
            Do(Step.write, over: processes) { p in
                Guard(phase[p] == "busy" && writeMessages.contains(buffer[p]) && queue.count < queueLimit)
                let r = buffer[p].assuming(Write.self)
                cache.set(Dictionary<Atom, [Atom: Atom]>.mapping(over: processes) { q in
                    If(p == q || cache[q][r.adr] != noValue, then: cache[q].updating(r.adr, to: r.val), else: cache[q])
                })
                queue.append(Pair<Atom, Request>.literal(p, Request.second(r)))
                buffer[p].set(Message.second(noValue))
                phase[p].set("done")
            }
            Do(Step.flush) {
                Guard(!queue.isEmpty && writes.contains(queue.head().second()))
                let r = queue.head().second().assuming(Write.self)
                memory[r.adr].set(r.val)
                queue.set(queue.tail())
            }
            Do(Step.fill) {
                Guard(!queue.isEmpty && !writes.contains(queue.head().second()))
                let p = queue.head().first()
                let a = queue.head().second().assuming(Read.self).adr
                cache[p][a].set(omem[a])
                queue.set(queue.tail())
            }
            Do(Step.evict, over: processes, addresses) { p, a in
                Guard(phase[p] != "waiting" || buffer[p].assuming(Read.self).adr != a)
                cache[p][a].set(noValue)
            }
            Do(Step.respond, over: processes) { p in
                Guard(phase[p] == "done")
                memoryInterface.set(Pair<Atom, Message>.literal(p, buffer[p]))
                phase[p].set("rdy")
            }
            let bufferOK = buffer.keys == processes && processes.allSatisfy { p in requestMessages.union(replyValues).contains(buffer[p]) }
            Invariant("TypeInvariant") {
                memory.keys == addresses && addresses.allSatisfy { a in values.contains(memory[a]) }
                    && phase.keys == processes && cache.keys == processes && bufferOK
                    && processes.allSatisfy { p in Set<String>(["rdy","busy","waiting","done"]).contains(phase[p])
                        && cache[p].keys == addresses && addresses.allSatisfy { a in values.inserting(noValue).contains(cache[p][a]) } }
                    && IntRange(1, through: queue.count).allSatisfy { i in processes.contains(queue[i].first()) && reads.union(writes).contains(queue[i].second()) }
            }
            Invariant("Coherence") {
                processes.allSatisfy { p in processes.allSatisfy { q in addresses.allSatisfy { a in
                    cache[p][a] == noValue || cache[q][a] == noValue || cache[p][a] == cache[q][a]
                } } }
            }
            Invariant("LM_Inner_TypeInvariant") {
                Functions(from: addresses, to: values).contains(omem)
                    && octl.keys == processes && bufferOK
                    && processes.allSatisfy { p in Set<String>(["rdy","busy","done"]).contains(octl[p]) }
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
                Map(\.messageBuffer, projecting: buffer)
                Map(\.memoryInterface, projecting: memoryInterface)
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

    package static var scenarios: [Run] { get throws { try [upstream] } }
}
