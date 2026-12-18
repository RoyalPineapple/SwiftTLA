// The cache queues misses and writes, and refines the internal memory's request and reply protocol.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/CachingMemory/MCWriteThroughCache.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCWriteThroughCache")
package struct WriteThroughCacheModel {
    package enum Atom: CaseIterable {
        case p1, p2, a1, a2, a3, v1, v2
        @TLAName("NoVal") case noVal
    }
    package enum OperationKind: String, CaseIterable {
        case read = "Rd", write = "Wr"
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
    @TLAName("QLen") package let queueLimit: Int
    @TLAName("Proc") @TLADomain(Subsets(of: Set<Atom>([Atom.p1, Atom.p2]))) package let processes: Set<Atom>
    @TLAName("Adr") @TLADomain(Subsets(of: Set<Atom>([Atom.a1, Atom.a2, Atom.a3]))) package let addresses: Set<Atom>
    @TLAName("Val") @TLADomain(Subsets(of: Set<Atom>([Atom.v1, Atom.v2]))) package let values: Set<Atom>
    @TLAName("NoVal_1") @TLADomain(Set<Atom>([Atom.noVal])) package let noValue: Atom

    @TLAName("wmem") private(set) package var memory: [Atom: Atom]
    @TLAName("ctl") private(set) package var phase: [Atom: String]
    @TLAName("buf") private(set) package var buffer: [Atom: Message]
    private(set) package var cache: [Atom: [Atom: Atom]]
    @TLAName("memQ") private(set) package var queue: [Pair<Atom, Request>]
    @TLAName("memInt") private(set) package var memoryInterface: Pair<Atom, Message>

    init(queueLimit: Int, processes: Set<Atom>, addresses: Set<Atom>, values: Set<Atom>, noValue: Atom) {
        self.queueLimit = queueLimit
        self.processes = processes
        self.addresses = addresses
        self.values = values
        self.noValue = noValue
        memory = anyOf(Dictionary.all(from: addresses, to: values))
        phase = Dictionary(uniqueKeysWithValues: processes.map { p in (p, "rdy") })
        buffer = Dictionary(uniqueKeysWithValues: processes.map { p in (p, Message.second(noValue)) })
        cache = Dictionary(uniqueKeysWithValues: processes.map { p in
            (p, Dictionary(uniqueKeysWithValues: addresses.map { a in (a, noValue) }))
        })
        queue = []
        memoryInterface = Pair(first: processes.first(where: { _ in true })!, second: Message.second(noValue))
    }

    var reads: Set<Request> {
        Set(addresses.map { a in Request.first(Read(op: OperationKind.read, adr: a)) })
    }

    var writes: Set<Request> {
        Set(addresses.flatMap { a in values.map { v in Request.second(Write(op: OperationKind.write, adr: a, val: v)) } })
    }

    var requestMessages: Set<Message> {
        Set(reads.union(writes).map { request in Message.first(request) })
    }

    var writeMessages: Set<Message> {
        Set(writes.map { request in Message.first(request) })
    }

    var replyValues: Set<Message> {
        Set(values.union(Set([noValue])).map { v in Message.second(v) })
    }

    static func latestValue(
        _ address: Atom, _ queue: [Pair<Atom, Request>], _ written: Set<Request>, _ memory: [Atom: Atom]
    ) -> Atom {
        let writesToAddress = Set((0..<queue.count).filter { index in
            written.contains(queue[index].second) && queue[index].second.secondValue!.adr == address
        })
        return writesToAddress.isEmpty ? memory[address]! : queue[writesToAddress.first(where: { index in
            writesToAddress.allSatisfy { other in other <= index }
        })!].second.secondValue!.val
    }

    // Applying the queued writes in order leaves the last write at each address.
    static func projectedMemory(
        _ addresses: Set<Atom>, _ queue: [Pair<Atom, Request>], _ writes: Set<Request>, _ memory: [Atom: Atom]
    ) -> [Atom: Atom] {
        Dictionary(uniqueKeysWithValues: addresses.map { a in (a, latestValue(a, queue, writes, memory)) })
    }

    static func projectedPhase(_ processes: Set<Atom>, _ phase: [Atom: String]) -> [Atom: String] {
        Dictionary(uniqueKeysWithValues: processes.map { p in (p, phase[p]! == "waiting" ? "busy" : phase[p]!) })
    }

    var omem: [Atom: Atom] { Self.projectedMemory(addresses, queue, writes, memory) }
    var octl: [Atom: String] { Self.projectedPhase(processes, phase) }

    @TLAName("Req") @Action mutating func request(@In(\Self.processes) p: Atom) throws {
        try require(phase[p]! == "rdy")
        let request = try oneOf(requestMessages)
        memoryInterface = Pair(first: p, second: request)
        buffer[p] = request
        phase[p] = "busy"
    }

    @TLAName("RdMiss") @Action mutating func miss(@In(\Self.processes) p: Atom) throws {
        try require(phase[p]! == "busy" && !writeMessages.contains(buffer[p]!))
        let request = buffer[p]!.firstValue!
        let address = request.firstValue!.adr
        try require(cache[p]![address]! == noValue && queue.count < queueLimit)
        queue.append(Pair(first: p, second: request))
        phase[p] = "waiting"
    }

    @TLAName("DoRd") @Action mutating func read(@In(\Self.processes) p: Atom) throws {
        try require((phase[p]! == "busy" || phase[p]! == "waiting") && !writeMessages.contains(buffer[p]!))
        let cached = cache[p]![buffer[p]!.firstValue!.firstValue!.adr]!
        try require(cached != noValue)
        buffer[p] = Message.second(cached)
        phase[p] = "done"
    }

    static func updatedCache(_ entries: [Atom: Atom], _ address: Atom, _ value: Atom) -> [Atom: Atom] {
        Dictionary(uniqueKeysWithValues: Set(entries.keys).map { a in (a, a == address ? value : entries[a]!) })
    }

    @TLAName("DoWr") @Action mutating func write(@In(\Self.processes) p: Atom) throws {
        try require(phase[p]! == "busy" && writeMessages.contains(buffer[p]!) && queue.count < queueLimit)
        let request = buffer[p]!.firstValue!
        let write = request.secondValue!
        cache = Dictionary(uniqueKeysWithValues: processes.map { q in
            (q, p == q || cache[q]![write.adr]! != noValue
                ? Self.updatedCache(cache[q]!, write.adr, write.val) : cache[q]!)
        })
        queue.append(Pair(first: p, second: request))
        buffer[p] = Message.second(noValue)
        phase[p] = "done"
    }

    @TLAName("MemQWr") @Action mutating func flush() throws {
        try require(!queue.isEmpty && writes.contains(queue[0].second))
        let write = queue[0].second.secondValue!
        memory[write.adr] = write.val
        queue = Array(queue.dropFirst())
    }

    @TLAName("MemQRd") @Action mutating func fill() throws {
        try require(!queue.isEmpty && !writes.contains(queue[0].second))
        let p = queue[0].first
        let a = queue[0].second.firstValue!.adr
        cache[p]![a] = omem[a]!
        queue = Array(queue.dropFirst())
    }

    @TLAName("Evict") @Action mutating func evict(@In(\Self.processes) p: Atom, @In(\Self.addresses) a: Atom) throws {
        try require(phase[p]! != "waiting" || buffer[p]!.firstValue!.firstValue!.adr != a)
        cache[p]![a] = noValue
    }

    @TLAName("Rsp") @Action mutating func respond(@In(\Self.processes) p: Atom) throws {
        try require(phase[p]! == "done")
        memoryInterface = Pair(first: p, second: buffer[p]!)
        phase[p] = "rdy"
    }

    var bufferOK: Bool {
        Set(buffer.keys) == processes && processes.allSatisfy { p in requestMessages.union(replyValues).contains(buffer[p]!) }
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(memory.keys) == addresses && addresses.allSatisfy { a in values.contains(memory[a]!) }
            && Set(phase.keys) == processes && Set(cache.keys) == processes && bufferOK
            && processes.allSatisfy { p in
                Set(["rdy", "busy", "waiting", "done"]).contains(phase[p]!)
                    && Set(cache[p]!.keys) == addresses
                    && addresses.allSatisfy { a in values.union(Set([noValue])).contains(cache[p]![a]!) }
            }
            && (0..<queue.count).allSatisfy { i in processes.contains(queue[i].first) && reads.union(writes).contains(queue[i].second) }
    }

    @TLAName("Coherence") @Invariant var coherence: Bool {
        processes.allSatisfy { p in processes.allSatisfy { q in addresses.allSatisfy { a in
            cache[p]![a]! == noValue || cache[q]![a]! == noValue || cache[p]![a]! == cache[q]![a]!
        } } }
    }

    @TLAName("LM_Inner_TypeInvariant") @Invariant var innerTypeInvariant: Bool {
        Dictionary.all(from: addresses, to: values).contains(omem)
            && Set(octl.keys) == processes && bufferOK
            && processes.allSatisfy { p in Set(["rdy", "busy", "done"]).contains(octl[p]!) }
    }

    @TLAName("LM_Inner_ISpec") @Refinement(behavior: .initialAndNext)
    var inner: (configuration: InternalMemoryModel.Configuration, state: InternalMemoryModel.State) {
        get throws {
            (configuration: try .init(processes: SwiftTLA.formalProjection(processes), addresses: SwiftTLA.formalProjection(addresses),
                                      values: SwiftTLA.formalProjection(values), noValue: SwiftTLA.formalProjection(noValue)),
             state: .init(memory: SwiftTLA.formalProjection(omem), requestPhase: SwiftTLA.formalProjection(octl),
                          messageBuffer: SwiftTLA.formalProjection(buffer), memoryInterface: SwiftTLA.formalProjection(memoryInterface)))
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
