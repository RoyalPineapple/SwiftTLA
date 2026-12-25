// The scheduling allocator with clients that keep their own state and talk to it through a network of messages.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/allocator/AllocatorImplementation.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("AllocatorImplementation") @TLAModel
package struct AllocatorImplementationModel {
    package enum Client: CaseIterable {
        case c1, c2, c3
    }

    package enum Resource: CaseIterable {
        case r1, r2
    }

    package enum Kind: String, CaseIterable, Sendable {
        case request
        case allocate
        case giveBack = "return"
    }

    package struct Message: Hashable, Sendable {
        package let type: Kind
        package let clt: Client
        package let rsrc: Set<Resource>
    }

    @TLAName("Clients") package let clients: Set<Client>
    @TLAName("Resources") package let resources: Set<Resource>

    // The allocator's variables.
    private(set) package var unsat: TotalMap<Client, Set<Resource>>
    private(set) package var alloc: TotalMap<Client, Set<Resource>>
    private(set) package var sched: [Client] = [Client]()
    // The clients' variables.
    private(set) package var requests: TotalMap<Client, Set<Resource>>
    private(set) package var holding: TotalMap<Client, Set<Resource>>
    // Messages in transit between the clients and the allocator.
    private(set) package var network: Set<Message> = []

    init(clients: Set<Client>, resources: Set<Resource>) {
        self.clients = clients
        self.resources = resources
        unsat = TotalMap(keys: clients, repeating: Set<Resource>())
        alloc = TotalMap(keys: clients, repeating: Set<Resource>())
        requests = TotalMap(keys: clients, repeating: Set<Resource>())
        holding = TotalMap(keys: clients, repeating: Set<Resource>())
    }

    var choices: Set<Set<Resource>> { Set.all(subsetsOf: resources) }

    func messagesOfKind(_ kind: Kind) -> Set<Message> {
        Set(clients.flatMap { client in choices.map { chosen in Message(type: kind, clt: client, rsrc: chosen) } })
    }

    @TLAName("Messages") var messages: Set<Message> {
        messagesOfKind(Kind.request).union(messagesOfKind(Kind.allocate)).union(messagesOfKind(Kind.giveBack))
    }

    var waiting: Set<Client> {
        clients.filter { client in !unsat[client].isEmpty && !sched.contains(client) }
    }

    // A client with no pending request and nothing held asks the allocator for a nonempty set.
    @TLAName("Request") @Action
    mutating func request(@In(\Self.clients) client: Client, @In(\Self.choices) requested: Set<Resource>) throws {
        try #when(requests[client].isEmpty && holding[client].isEmpty && !requested.isEmpty)
        requests[client] = requested
        network.insert(Message(type: .request, clt: client, rsrc: requested))
    }

    // The allocator takes a request only once everything it gave that client has come back.
    @Fair(.each) @TLAName("RReq") @Action mutating func receiveRequest(@In(\Self.messages) message: Message) throws {
        try #when(network.contains(message) && message.type == .request)
        try #when(alloc[message.clt].isEmpty)
        unsat[message.clt] = message.rsrc
        network.remove(message)
    }

    @TLAName("Allocate") @Action
    mutating func allocate(@In(\Self.clients) client: Client, @In(\Self.choices) granted: Set<Resource>) throws {
        try #when(!granted.isEmpty && granted.isSubset(of: unsat[client]))
        try #when(clients.allSatisfy { other in alloc[other].intersection(granted).isEmpty })
        let index = try #oneOf(0..<sched.count)
        try #when(sched[index] == client)
        try #when((0..<index).allSatisfy { prior in unsat[sched[prior]].intersection(granted).isEmpty })
        if granted == unsat[client] {
            sched.remove(at: index)
        }
        alloc[client].formUnion(granted)
        unsat[client] = unsat[client].subtracting(granted)
        network.insert(Message(type: .allocate, clt: client, rsrc: granted))
    }

    @Fair(.each) @TLAName("RAlloc") @Action mutating func receiveAllocation(@In(\Self.messages) message: Message) throws {
        try #when(network.contains(message) && message.type == .allocate)
        holding[message.clt].formUnion(message.rsrc)
        requests[message.clt] = requests[message.clt].subtracting(message.rsrc)
        network.remove(message)
    }

    // A client may return resources before its whole request is met.
    @TLAName("Return") @Action
    mutating func giveBack(@In(\Self.clients) client: Client, @In(\Self.choices) returned: Set<Resource>) throws {
        try #when(!returned.isEmpty && returned.isSubset(of: holding[client]))
        holding[client] = holding[client].subtracting(returned)
        network.insert(Message(type: .giveBack, clt: client, rsrc: returned))
    }

    @Fair(.each) @TLAName("RRet") @Action mutating func receiveReturn(@In(\Self.messages) message: Message) throws {
        try #when(network.contains(message) && message.type == .giveBack)
        alloc[message.clt] = alloc[message.clt].subtracting(message.rsrc)
        network.remove(message)
    }

    @Fair @TLAName("Schedule") @Action
    mutating func schedule() throws {
        try #when(!waiting.isEmpty)
        let order = try #oneOf(Array.all(of: waiting, counts: waiting.count...waiting.count))
        try #when(waiting.allSatisfy { client in order.contains(client) })
        sched.append(contentsOf: order)
    }

    // Only a full return with no pending request changes this client's flag.
    @Fairness func fullReturn(client: Client) -> FairnessRule<Action> {
        .weak(.giveBack, on: requests[client].isEmpty && holding[client].isEmpty)
    }

    @Fairness func allocation(@In(\Self.clients) client: Client) -> FairnessRule<Action> {
        .weak(anyOf: [.allocate(client: client)])
    }

    @TLAName("TypeInvariant") @Invariant var typed: Bool {
        sched.allSatisfy { client in clients.contains(client) }
            && Set(unsat.keys) == clients && Set(alloc.keys) == clients
            && Set(requests.keys) == clients && Set(holding.keys) == clients
            && clients.allSatisfy { client in
                unsat[client].isSubset(of: resources) && alloc[client].isSubset(of: resources)
                    && requests[client].isSubset(of: resources) && holding[client].isSubset(of: resources)
            }
            && network.isSubset(of: messages)
    }

    @TLAName("ResourceMutex") @Invariant var resourceMutex: Bool {
        clients.allSatisfy { first in
            clients.allSatisfy { second in first == second || holding[first].intersection(holding[second]).isEmpty }
        }
    }

    func inTransit(_ kind: Kind, _ client: Client) -> Set<Set<Resource>> {
        Set(network.filter { message in message.type == kind && message.clt == client }.map { message in message.rsrc })
    }

    func flattened(_ sets: Set<Set<Resource>>) -> Set<Resource> {
        resources.filter { resource in sets.contains { chosen in chosen.contains(resource) } }
    }

    var allocatorInvariant: Bool {
        sched.allSatisfy { client in !unsat[client].isEmpty }
            && waiting.allSatisfy { client in !unsat[client].isEmpty }
            && (0..<sched.count).allSatisfy { index in
                (0..<index).allSatisfy { prior in alloc[sched[index]].intersection(unsat[sched[prior]]).isEmpty }
            }
            && (0..<sched.count).allSatisfy { index in
                unsat[sched[index]].allSatisfy { resource in
                    clients.allSatisfy { client in !alloc[client].contains(resource) }
                        || (0..<index).contains { prior in
                            unsat[sched[prior]].contains(resource) || alloc[sched[prior]].contains(resource)
                        }
                        || clients.contains { client in !sched.contains(client) && alloc[client].contains(resource) }
                }
            }
    }

    @TLAName("Invariant") @Invariant var invariant: Bool {
        allocatorInvariant && clients.allSatisfy { client in
            inTransit(Kind.request, client).count <= 1
                && requests[client] == unsat[client].union(flattened(inTransit(Kind.request, client)))
                    .union(flattened(inTransit(Kind.allocate, client)))
                && alloc[client] == holding[client].union(flattened(inTransit(Kind.allocate, client)))
                    .union(flattened(inTransit(Kind.giveBack, client)))
        }
    }

    @TLAName("SchedAllocator") @Refinement var scheduling: SchedulingAllocatorModel {
        SchedulingAllocatorModel(
            clients: SwiftTLA.formalProjection(clients), resources: SwiftTLA.formalProjection(resources),
            unsat: SwiftTLA.formalProjection(unsat), alloc: SwiftTLA.formalProjection(alloc), sched: SwiftTLA.formalProjection(sched)
        )
    }
}
