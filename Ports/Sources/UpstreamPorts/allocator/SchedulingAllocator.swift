// A scheduler grants requests for resources and tracks which resources each client holds.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/allocator/SchedulingAllocator.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "SchedulingAllocator")
package struct SchedulingAllocatorModel {
    package enum Client: CaseIterable {
        case c1, c2, c3
    }

    package enum Resource: CaseIterable {
        case r1, r2
    }

    @TLAName("Clients") @TLADomain(Set<Set<Client>>([Set<Client>([.c1, .c2, .c3])])) package let clients: Set<Client>
    @TLAName("Resources") @TLADomain(Set<Set<Resource>>([Set<Resource>([.r1, .r2])])) package let resources: Set<Resource>

    private(set) package var unsat: [Client: Set<Resource>]
    private(set) package var alloc: [Client: Set<Resource>]
    private(set) package var sched: [Client] = [Client]()

    init(clients: Set<Client>, resources: Set<Resource>) {
        self.clients = clients
        self.resources = resources
        unsat = Dictionary(uniqueKeysWithValues: clients.map { client in (client, Set<Resource>()) })
        alloc = Dictionary(uniqueKeysWithValues: clients.map { client in (client, Set<Resource>()) })
    }

    var choices: Set<Set<Resource>> { Set.all(subsetsOf: resources) }

    var waiting: Set<Client> {
        clients.filter { client in !unsat[client]!.isEmpty && !sched.contains(client) }
    }

    @TLAName("Request") @Action
    mutating func request(@In(\Self.clients) client: Client, @In(\Self.choices) requested: Set<Resource>) throws {
        try require(unsat[client]!.isEmpty && alloc[client]!.isEmpty && !requested.isEmpty)
        unsat[client] = requested
    }

    @TLAName("Allocate") @Action
    mutating func allocate(@In(\Self.clients) client: Client, @In(\Self.choices) granted: Set<Resource>) throws {
        try require(!granted.isEmpty && granted.isSubset(of: unsat[client]!))
        try require(clients.allSatisfy { other in alloc[other]!.intersection(granted).isEmpty })
        let index = try oneOf(0..<sched.count)
        try require(sched[index] == client)
        try require((0..<index).allSatisfy { prior in unsat[sched[prior]]!.intersection(granted).isEmpty })
        if granted == unsat[client]! {
            sched.remove(at: index)
        }
        alloc[client] = alloc[client]!.union(granted)
        unsat[client] = unsat[client]!.subtracting(granted)
    }

    @TLAName("Return") @Action
    mutating func giveBack(@In(\Self.clients) client: Client, @In(\Self.choices) returned: Set<Resource>) throws {
        try require(!returned.isEmpty && returned.isSubset(of: alloc[client]!))
        alloc[client] = alloc[client]!.subtracting(returned)
    }

    @Fair @TLAName("Schedule") @Action
    mutating func schedule() throws {
        try require(!waiting.isEmpty)
        let order = try oneOf(Array.all(of: waiting, counts: waiting.count...waiting.count))
        try require(waiting.allSatisfy { client in order.contains(client) })
        sched.append(contentsOf: order)
    }

    // Only a full return with no outstanding request changes this client's flag.
    @Fairness func fullReturn(client: Client) -> FairnessRule<Action> {
        .weak(.giveBack, on: unsat[client]!.isEmpty && alloc[client]!.isEmpty)
    }

    @Fairness func allocation(@In(\Self.clients) client: Client) -> FairnessRule<Action> {
        .weak(anyOf: [.allocate(client: client)])
    }

    @TLAName("TypeInvariant") @Invariant var typed: Bool {
        sched.allSatisfy { client in clients.contains(client) }
            && Set(unsat.keys) == clients && Set(alloc.keys) == clients
            && clients.allSatisfy { client in
                unsat[client]!.isSubset(of: resources) && alloc[client]!.isSubset(of: resources)
            }
    }

    @TLAName("ResourceMutex") @Invariant var resourceMutex: Bool {
        clients.allSatisfy { first in
            clients.allSatisfy { second in first == second || alloc[first]!.intersection(alloc[second]!).isEmpty }
        }
    }

    @TLAName("AllocatorInvariant") @Invariant var allocatorInvariant: Bool {
        sched.allSatisfy { client in !unsat[client]!.isEmpty }
            && waiting.allSatisfy { client in !unsat[client]!.isEmpty }
            && (0..<sched.count).allSatisfy { index in
                (0..<index).allSatisfy { prior in alloc[sched[index]]!.intersection(unsat[sched[prior]]!).isEmpty }
            }
            && (0..<sched.count).allSatisfy { index in
                unsat[sched[index]]!.allSatisfy { resource in
                    clients.allSatisfy { client in !alloc[client]!.contains(resource) }
                        || (0..<index).contains { prior in
                            unsat[sched[prior]]!.contains(resource) || alloc[sched[prior]]!.contains(resource)
                        }
                        || clients.contains { client in !sched.contains(client) && alloc[client]!.contains(resource) }
                }
            }
    }

    @TLAName("ClientsWillReturn") @Temporal func clientsWillReturn(@In(\Self.clients) client: Client) -> TemporalProperty {
        .leadsTo(unsat[client]!.isEmpty, alloc[client]!.isEmpty)
    }

    @TLAName("ClientsWillObtain") @Temporal func clientsWillObtain(@In(\Self.clients) client: Client) -> TemporalProperty {
        .all([
            .leadsTo(unsat[client]!.contains(Resource.r1), alloc[client]!.contains(Resource.r1)),
            .leadsTo(unsat[client]!.contains(Resource.r2), alloc[client]!.contains(Resource.r2)),
        ])
    }

    @TLAName("InfOftenSatisfied") @Temporal func oftenSatisfied(@In(\Self.clients) client: Client) -> TemporalProperty {
        .alwaysEventually(unsat[client]!.isEmpty)
    }

    @TLAName("SimpleAllocator") @Refinement
    var simple: (configuration: SimpleAllocatorModel.Configuration, state: SimpleAllocatorModel.State) {
        get throws {
            (configuration: try .init(clients: SwiftTLA.formalProjection(clients), resources: SwiftTLA.formalProjection(resources)),
             state: .init(unsat: SwiftTLA.formalProjection(unsat), alloc: SwiftTLA.formalProjection(alloc)))
        }
    }
}

package enum SchedulingAllocatorChecks {
    package typealias Run = SchedulingAllocatorModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     label: "SchedulingAllocator",
                     configuration: .init(clients: [.c1, .c2, .c3], resources: [.r1, .r2]),
                     checking: [.TypeInvariant, .ResourceMutex, .AllocatorInvariant, .ClientsWillReturn, .ClientsWillObtain, .InfOftenSatisfied])
        }
    }

    package static var refinement: Run {
        get throws {
            try .run("refinement",
                     label: "AllocatorRefinement",
                     configuration: .init(clients: [.c1, .c2, .c3], resources: [.r1, .r2]),
                     checking: [.SimpleAllocator])
        }
    }

    package static var scenarios: [Run] { get throws { try [published, refinement] } }
}
