// Clients request resources, receive an allocation, and give resources back.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/allocator/SimpleAllocator.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "SimpleAllocator")
package struct SimpleAllocatorModel {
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

    init(clients: Set<Client>, resources: Set<Resource>) {
        self.clients = clients
        self.resources = resources
        unsat = Dictionary(uniqueKeysWithValues: clients.map { client in (client, Set<Resource>()) })
        alloc = Dictionary(uniqueKeysWithValues: clients.map { client in (client, Set<Resource>()) })
    }

    var choices: Set<Set<Resource>> { Set.all(subsetsOf: resources) }

    @TLAName("Request") @Action
    mutating func request(@In(\Self.clients) client: Client, @In(\Self.choices) requested: Set<Resource>) throws {
        try require(unsat[client]!.isEmpty && alloc[client]!.isEmpty && !requested.isEmpty)
        unsat[client] = requested
    }

    @TLAName("Allocate") @Action
    mutating func allocate(@In(\Self.clients) client: Client, @In(\Self.choices) granted: Set<Resource>) throws {
        try require(!granted.isEmpty && granted.isSubset(of: unsat[client]!))
        try require(clients.allSatisfy { other in alloc[other]!.intersection(granted).isEmpty })
        alloc[client] = alloc[client]!.union(granted)
        unsat[client] = unsat[client]!.subtracting(granted)
    }

    @TLAName("Return") @Action
    mutating func giveBack(@In(\Self.clients) client: Client, @In(\Self.choices) returned: Set<Resource>) throws {
        try require(!returned.isEmpty && returned.isSubset(of: alloc[client]!))
        alloc[client] = alloc[client]!.subtracting(returned)
    }

    // Only a full return changes this client's emptiness flag.
    @Fairness func fullReturn(client: Client) -> FairnessRule<Action> {
        .weak(.giveBack, on: alloc[client]!.isEmpty)
    }

    @Fairness func allocation(@In(\Self.clients) client: Client) -> FairnessRule<Action> {
        .strong(anyOf: [.allocate(client: client)])
    }

    @TLAName("TypeInvariant") @Invariant var typed: Bool {
        Set(unsat.keys) == clients && Set(alloc.keys) == clients
            && clients.allSatisfy { client in
                unsat[client]!.isSubset(of: resources) && alloc[client]!.isSubset(of: resources)
            }
    }

    @TLAName("ResourceMutex") @Invariant var resourceMutex: Bool {
        clients.allSatisfy { first in
            clients.allSatisfy { second in first == second || alloc[first]!.intersection(alloc[second]!).isEmpty }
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
}

package enum SimpleAllocatorChecks {
    package typealias Run = SimpleAllocatorModel.Machine.ValidationScenario

    package static var published: Run {
        get throws {
            try .run("published",
                     label: "SimpleAllocator",
                     configuration: .init(clients: [.c1, .c2, .c3], resources: [.r1, .r2]),
                     checking: [.TypeInvariant, .ResourceMutex, .ClientsWillReturn, .ClientsWillObtain, .InfOftenSatisfied])
        }
    }
}
