// The cache queues misses and writes, and refines the internal memory's request and reply protocol.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/CachingMemory/MCWriteThroughCache.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCWriteThroughCache") @TLAModel
package struct WriteThroughCacheModel {
    package enum Atom: CaseIterable {
        case p1, p2, a1, a2, a3, v1, v2
        @TLAName("NoVal") case noVal
    }
    /// A memory request, upstream's `[op |-> "Rd", adr |-> a]` or `[op |-> "Wr", adr |-> a, val |-> v]`.
    @TLATag("op")
    package enum Request: Hashable, Sendable {
        @TLAName("Rd") case read(adr: Atom)
        @TLAName("Wr") case write(adr: Atom, val: Atom)
    }
    /// What a buffer or the interface holds: a request, or the value returned in reply.
    /// It has the shape of `InternalMemoryModel.Message`, which the refinement maps it to.
    package enum Message: Hashable, Sendable {
        case request(Request)
        case reply(Atom)
    }
    /// The memory interface, with the shape of `InternalMemoryModel.Interface`.
    package struct Interface: Hashable, Sendable {
        package let process: Atom
        package let message: Message
    }
    /// A request waiting in the memory queue, and the process that sent it.
    package struct QueuedRequest: Hashable, Sendable {
        package let process: Atom
        package let request: Request
    }
    @TLAName("QLen") package let queueLimit: Int
    @TLAName("Proc") package let processes: Set<Atom>
    @TLAName("Adr") package let addresses: Set<Atom>
    @TLAName("Val") package let values: Set<Atom>
    @TLAName("NoVal_1") package let noValue: Atom

    @TLAName("wmem") private(set) package var memory: TotalMap<Atom, Atom>
    @TLAName("ctl") private(set) package var phase: TotalMap<Atom, String>
    @TLAName("buf") private(set) package var buffer: TotalMap<Atom, Message>
    private(set) package var cache: TotalMap<Atom, TotalMap<Atom, Atom>>
    @TLAName("memQ") private(set) package var queue: [QueuedRequest]
    @TLAName("memInt") private(set) package var memoryInterface: Interface

    init(queueLimit: Int, processes: Set<Atom>, addresses: Set<Atom>, values: Set<Atom>, noValue: Atom) {
        self.queueLimit = queueLimit
        self.processes = processes
        self.addresses = addresses
        self.values = values
        self.noValue = noValue
        memory = #anyOf(TotalMap.all(from: addresses, to: values))
        phase = TotalMap(keys: processes) { p in "rdy" }
        buffer = TotalMap(keys: processes) { p in Message.reply(noValue) }
        cache = TotalMap(keys: processes) { p in TotalMap(keys: addresses) { a in noValue } }
        queue = []
        memoryInterface = Interface(process: #choose(from: processes) { _ in true }, message: Message.reply(noValue))
    }

    var reads: Set<Request> {
        Set(addresses.map { a in Request.read(adr: a) })
    }

    var writes: Set<Request> {
        Set(addresses.flatMap { a in values.map { v in Request.write(adr: a, val: v) } })
    }

    var requestMessages: Set<Message> {
        Set(reads.union(writes).map { request in Message.request(request) })
    }

    var writeMessages: Set<Message> {
        Set(writes.map { request in Message.request(request) })
    }

    var replyValues: Set<Message> {
        Set(values.union([noValue]).map { v in Message.reply(v) })
    }

    /// The address a request names.
    static func requestAddress(_ request: Request) -> Atom {
        switch request {
        case .read(let adr): adr
        case .write(let adr, _): adr
        }
    }

    /// The value at a request's address after it is applied to `current`: a write's value; a read changes nothing.
    static func storedValue(_ request: Request, over current: Atom) -> Atom {
        switch request {
        case .read: current
        case .write(_, let val): val
        }
    }

    static func latestValue(
        _ address: Atom, _ queue: [QueuedRequest], _ written: Set<Request>, _ memory: TotalMap<Atom, Atom>
    ) -> Atom {
        let writesToAddress = Set((0..<queue.count).filter { index in
            written.contains(queue[index].request) && Self.requestAddress(queue[index].request) == address
        })
        return writesToAddress.isEmpty ? memory[address] : Self.storedValue(queue[#choose(from: writesToAddress) { index in
            writesToAddress.allSatisfy { other in other <= index }
        }].request, over: memory[address])
    }

    // Applying the queued writes in order leaves the last write at each address.
    static func projectedMemory(
        _ addresses: Set<Atom>, _ queue: [QueuedRequest], _ writes: Set<Request>, _ memory: TotalMap<Atom, Atom>
    ) -> TotalMap<Atom, Atom> {
        TotalMap(keys: addresses) { a in latestValue(a, queue, writes, memory) }
    }

    static func projectedPhase(_ processes: Set<Atom>, _ phase: TotalMap<Atom, String>) -> TotalMap<Atom, String> {
        TotalMap(keys: processes) { p in phase[p] == "waiting" ? "busy" : phase[p] }
    }

    var omem: TotalMap<Atom, Atom> { Self.projectedMemory(addresses, queue, writes, memory) }
    var octl: TotalMap<Atom, String> { Self.projectedPhase(processes, phase) }

    @TLAName("Req") @Action mutating func request(@In(\Self.processes) p: Atom) throws {
        try #when(phase[p] == "rdy")
        let request = try #oneOf(requestMessages)
        memoryInterface = Interface(process: p, message: request)
        buffer[p] = request
        phase[p] = "busy"
    }

    @TLAName("RdMiss") @Action mutating func miss(@In(\Self.processes) p: Atom) throws {
        try #when(phase[p] == "busy" && !writeMessages.contains(buffer[p]))
        // A busy buffer that holds no write holds a read.
        let request = #choose(from: reads) { read in buffer[p] == Message.request(read) }
        let address = Self.requestAddress(request)
        try #when(cache[p][address] == noValue && queue.count < queueLimit)
        queue.append(QueuedRequest(process: p, request: request))
        phase[p] = "waiting"
    }

    @TLAName("DoRd") @Action mutating func read(@In(\Self.processes) p: Atom) throws {
        try #when((phase[p] == "busy" || phase[p] == "waiting") && !writeMessages.contains(buffer[p]))
        let request = #choose(from: reads) { read in buffer[p] == Message.request(read) }
        let cached = cache[p][Self.requestAddress(request)]
        try #when(cached != noValue)
        buffer[p] = Message.reply(cached)
        phase[p] = "done"
    }

    static func updatedCache(_ entries: TotalMap<Atom, Atom>, _ address: Atom, _ value: Atom) -> TotalMap<Atom, Atom> {
        TotalMap(keys: entries.keys) { a in a == address ? value : entries[a] }
    }

    @TLAName("DoWr") @Action mutating func write(@In(\Self.processes) p: Atom) throws {
        try #when(phase[p] == "busy" && writeMessages.contains(buffer[p]) && queue.count < queueLimit)
        let request = #choose(from: writes) { write in buffer[p] == Message.request(write) }
        switch request {
        case .write(let adr, let val):
            cache = TotalMap(keys: processes) { q in
                p == q || cache[q][adr] != noValue ? Self.updatedCache(cache[q], adr, val) : cache[q]
            }
        case .read:
            break
        }
        queue.append(QueuedRequest(process: p, request: request))
        buffer[p] = Message.reply(noValue)
        phase[p] = "done"
    }

    @TLAName("MemQWr") @Action mutating func flush() throws {
        try #when(!queue.isEmpty && writes.contains(queue[0].request))
        switch queue[0].request {
        case .write(let adr, let val):
            memory[adr] = val
        case .read:
            break
        }
        queue.remove(at: 0)
    }

    @TLAName("MemQRd") @Action mutating func fill() throws {
        try #when(!queue.isEmpty && !writes.contains(queue[0].request))
        let p = queue[0].process
        let a = Self.requestAddress(queue[0].request)
        cache[p][a] = omem[a]
        queue.remove(at: 0)
    }

    @TLAName("Evict") @Action mutating func evict(@In(\Self.processes) p: Atom, @In(\Self.addresses) a: Atom) throws {
        // A waiting buffer holds a read, so its address is `a` exactly when it holds the read of `a`.
        try #when(phase[p] != "waiting" || buffer[p] != Message.request(Request.read(adr: a)))
        cache[p][a] = noValue
    }

    @TLAName("Rsp") @Action mutating func respond(@In(\Self.processes) p: Atom) throws {
        try #when(phase[p] == "done")
        memoryInterface = Interface(process: p, message: buffer[p])
        phase[p] = "rdy"
    }

    var bufferOK: Bool {
        Set(buffer.keys) == processes && processes.allSatisfy { p in requestMessages.union(replyValues).contains(buffer[p]) }
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(memory.keys) == addresses && addresses.allSatisfy { a in values.contains(memory[a]) }
            && Set(phase.keys) == processes && Set(cache.keys) == processes && bufferOK
            && processes.allSatisfy { p in
                Set(["rdy", "busy", "waiting", "done"]).contains(phase[p])
                    && Set(cache[p].keys) == addresses
                    && addresses.allSatisfy { a in values.union([noValue]).contains(cache[p][a]) }
            }
            && (0..<queue.count).allSatisfy { i in processes.contains(queue[i].process) && reads.union(writes).contains(queue[i].request) }
    }

    @TLAName("Coherence") @Invariant var coherence: Bool {
        processes.allSatisfy { p in processes.allSatisfy { q in addresses.allSatisfy { a in
            cache[p][a] == noValue || cache[q][a] == noValue || cache[p][a] == cache[q][a]
        } } }
    }

    @TLAName("LM_Inner_TypeInvariant") @Invariant var innerTypeInvariant: Bool {
        Set(omem.keys) == addresses && addresses.allSatisfy { a in values.contains(omem[a]) }
            && Set(octl.keys) == processes && bufferOK
            && processes.allSatisfy { p in Set(["rdy", "busy", "done"]).contains(octl[p]) }
    }

    @TLAName("LM_Inner_ISpec") @Refinement(behavior: .initialAndNext)
    var inner: (configuration: InternalMemoryModel.Configuration, state: InternalMemoryModel.State) {
        get throws {
            (configuration: .init(processes: SwiftTLA.formalProjection(processes), addresses: SwiftTLA.formalProjection(addresses),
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
            .run("Upstream",
                     configuration: .init(queueLimit: 1, processes: [.p1, .p2], addresses: [.a1], values: [.v1, .v2], noValue: .noVal),
                     checking: [.TypeInvariant, .Coherence, .LM_Inner_TypeInvariant, .LM_Inner_ISpec])
        }
    }
}
