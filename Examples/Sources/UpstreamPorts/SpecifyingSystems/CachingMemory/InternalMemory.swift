// The memory handles a request, performs the operation, and returns a response.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/CachingMemory/InternalMemory.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCInternalMemory") @TLAModel
package struct InternalMemoryModel {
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
    package enum Message: Hashable, Sendable {
        case request(Request)
        case reply(Atom)
    }
    /// The memory interface: the process that last sent or received, and what it sent or received.
    package struct Interface: Hashable, Sendable {
        package let process: Atom
        package let message: Message
    }
    @TLAName("Proc") package let processes: Set<Atom>
    @TLAName("Adr") package let addresses: Set<Atom>
    @TLAName("Val") package let values: Set<Atom>
    @TLAName("NoVal_1") package let noValue: Atom

    @TLAName("mem") private(set) package var memory: TotalMap<Atom, Atom>
    @TLAName("ctl") private(set) package var requestPhase: TotalMap<Atom, String>
    @TLAName("buf") private(set) package var messageBuffer: TotalMap<Atom, Message>
    @TLAName("memInt") private(set) package var memoryInterface: Interface

    init(processes: Set<Atom>, addresses: Set<Atom>, values: Set<Atom>, noValue: Atom) {
        self.processes = processes
        self.addresses = addresses
        self.values = values
        self.noValue = noValue
        memory = #anyOf(TotalMap.all(from: addresses, to: values))
        requestPhase = TotalMap(keys: processes) { p in "rdy" }
        messageBuffer = TotalMap(keys: processes) { p in Message.reply(noValue) }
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

    var replyValues: Set<Message> {
        Set(values.union([noValue]).map { v in Message.reply(v) })
    }

    @TLAName("Req") @Action mutating func acceptRequest(@In(\Self.processes) p: Atom) throws {
        try #when(requestPhase[p] == "rdy")
        let request = try #oneOf(requestMessages)
        memoryInterface = Interface(process: p, message: request)
        messageBuffer[p] = request
        requestPhase[p] = "busy"
    }

    @TLAName("Do") @Action mutating func serviceRequest(@In(\Self.processes) p: Atom) throws {
        try #when(requestPhase[p] == "busy")
        // A busy buffer holds the request that `Req` took, so its `reply` arm is never taken.
        switch messageBuffer[p] {
        case .request(let request):
            switch request {
            case .write(let adr, let val):
                memory[adr] = val
                messageBuffer[p] = Message.reply(noValue)
            case .read(let adr):
                messageBuffer[p] = Message.reply(memory[adr])
            }
        case .reply:
            break
        }
        requestPhase[p] = "done"
    }

    @TLAName("Rsp") @Action mutating func sendReply(@In(\Self.processes) p: Atom) throws {
        try #when(requestPhase[p] == "done")
        memoryInterface = Interface(process: p, message: messageBuffer[p])
        requestPhase[p] = "rdy"
    }

    @Fairness func progress(@In(\Self.processes) p: Atom) -> FairnessRule<Action> {
        .weak(anyOf: [.serviceRequest(p: p), .sendReply(p: p)])
    }

    // ISpec is the same action relation with no fairness clauses.
    @Fairness var ISpec: FairnessRule<Action> { .excluding([.serviceRequest, .sendReply]) }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(memory.keys) == addresses && addresses.allSatisfy { a in values.contains(memory[a]) }
            && Set(requestPhase.keys) == processes && Set(messageBuffer.keys) == processes
            && processes.allSatisfy { p in
                Set(["rdy", "busy", "done"]).contains(requestPhase[p])
                    && requestMessages.union(replyValues).contains(messageBuffer[p])
            }
    }

    @TLAName("LivenessProperty") @Temporal func livenessProperty(@In(\Self.processes) p: Atom) -> TemporalProperty {
        .leadsTo(requestPhase[p] == "busy", requestPhase[p] == "rdy")
    }

    @TLAName("Liveness") @Temporal func liveness(@In(\Self.processes) p: Atom) -> TemporalProperty {
        .all([
            .leadsTo(requestPhase[p] == "busy", requestPhase[p] != "busy"),
            .leadsTo(requestPhase[p] == "done", requestPhase[p] != "done")
        ])
    }
}

package enum InternalMemoryChecks {
    package typealias Run = InternalMemoryModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            .run("Upstream",
                     configuration: .init(processes: [.p1, .p2], addresses: [.a1, .a2, .a3], values: [.v1, .v2], noValue: .noVal),
                     checking: [.TypeInvariant],
                     fairness: .ISpec)
        }
    }

    package static var live: Run {
        get throws {
            .run("Live",
                     configuration: .init(processes: [.p1, .p2], addresses: [.a1, .a2, .a3], values: [.v1, .v2], noValue: .noVal),
                     checking: [.LivenessProperty, .Liveness])
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, live] } }
}
