// The memory handles a request, performs the operation, and returns a response.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/CachingMemory/InternalMemory.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCInternalMemory")
package struct InternalMemoryModel {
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
    @TLAName("Proc") @TLADomain(Subsets(of: Set<Atom>([Atom.p1, Atom.p2]))) package let processes: Set<Atom>
    @TLAName("Adr") @TLADomain(Subsets(of: Set<Atom>([Atom.a1, Atom.a2, Atom.a3]))) package let addresses: Set<Atom>
    @TLAName("Val") @TLADomain(Subsets(of: Set<Atom>([Atom.v1, Atom.v2]))) package let values: Set<Atom>
    @TLAName("NoVal_1") @TLADomain(Set<Atom>([Atom.noVal])) package let noValue: Atom

    @TLAName("mem") private(set) package var memory: [Atom: Atom]
    @TLAName("ctl") private(set) package var requestPhase: [Atom: String]
    @TLAName("buf") private(set) package var messageBuffer: [Atom: Message]
    @TLAName("memInt") private(set) package var memoryInterface: Pair<Atom, Message>

    init(processes: Set<Atom>, addresses: Set<Atom>, values: Set<Atom>, noValue: Atom) {
        self.processes = processes
        self.addresses = addresses
        self.values = values
        self.noValue = noValue
        memory = anyOf(Dictionary.all(from: addresses, to: values))
        requestPhase = Dictionary(uniqueKeysWithValues: processes.map { p in (p, "rdy") })
        messageBuffer = Dictionary(uniqueKeysWithValues: processes.map { p in (p, Message.second(noValue)) })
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

    @TLAName("Req") @Action mutating func acceptRequest(@In(\Self.processes) p: Atom) throws {
        try require(requestPhase[p]! == "rdy")
        let request = try oneOf(requestMessages)
        memoryInterface = Pair(first: p, second: request)
        messageBuffer[p] = request
        requestPhase[p] = "busy"
    }

    @TLAName("Do") @Action mutating func serviceRequest(@In(\Self.processes) p: Atom) throws {
        try require(requestPhase[p]! == "busy")
        let request = messageBuffer[p]!
        if writeMessages.contains(request) {
            let write = request.firstValue!.secondValue!
            memory[write.adr] = write.val
            messageBuffer[p] = Message.second(noValue)
        } else {
            let read = request.firstValue!.firstValue!
            messageBuffer[p] = Message.second(memory[read.adr]!)
        }
        requestPhase[p] = "done"
    }

    @TLAName("Rsp") @Action mutating func sendReply(@In(\Self.processes) p: Atom) throws {
        try require(requestPhase[p]! == "done")
        memoryInterface = Pair(first: p, second: messageBuffer[p]!)
        requestPhase[p] = "rdy"
    }

    @Fairness func progress(@In(\Self.processes) p: Atom) -> FairnessRule<Action> {
        .weak(anyOf: [.serviceRequest(p: p), .sendReply(p: p)])
    }

    // ISpec is the same action relation with no fairness clauses.
    @Fairness var ISpec: FairnessRule<Action> { .excluding([.serviceRequest, .sendReply]) }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(memory.keys) == addresses && addresses.allSatisfy { a in values.contains(memory[a]!) }
            && Set(requestPhase.keys) == processes && Set(messageBuffer.keys) == processes
            && processes.allSatisfy { p in
                Set(["rdy", "busy", "done"]).contains(requestPhase[p]!)
                    && requestMessages.union(replyValues).contains(messageBuffer[p]!)
            }
    }

    @TLAName("LivenessProperty") @Temporal func livenessProperty(@In(\Self.processes) p: Atom) -> TemporalProperty {
        .leadsTo(requestPhase[p]! == "busy", requestPhase[p]! == "rdy")
    }

    @TLAName("Liveness") @Temporal func liveness(@In(\Self.processes) p: Atom) -> TemporalProperty {
        .all([
            .leadsTo(requestPhase[p]! == "busy", requestPhase[p]! != "busy"),
            .leadsTo(requestPhase[p]! == "done", requestPhase[p]! != "done")
        ])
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
