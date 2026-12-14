// Clients request resources, receive an allocation, and give resources back.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/allocator/SimpleAllocator.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SimpleAllocatorModel {
    package enum Client: CaseIterable {
        case c1, c2, c3
    }

    package enum Resource: CaseIterable {
        case r1, r2
    }

    package struct Configuration {
        @TLAName("Clients") @TLADomain(Set<Set<Client>>([Set<Client>([.c1, .c2, .c3])])) package let clients: Set<Client>
        @TLAName("Resources") @TLADomain(Set<Set<Resource>>([Set<Resource>([.r1, .r2])])) package let resources: Set<Resource>
    }

    package struct State {
        package var unsat: [Client: Set<Resource>]
        package var alloc: [Client: Set<Resource>]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Request") case request(client: Client, requested: Set<Resource>)
        @TLAName("Allocate") case allocate(client: Client, granted: Set<Resource>)
        @TLAName("Return") case giveBack(client: Client, returned: Set<Resource>)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SimpleAllocator") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.finiteSets)
            let clients = config.clients
            let resources = config.resources
            let choices = Subsets(of: resources)
            let state = State.initially(in: scope,
                unsat: .value(Dictionary<Client, Set<Resource>>.mapping(over: clients) { _ in Set<Resource>() }),
                alloc: .value(Dictionary<Client, Set<Resource>>.mapping(over: clients) { _ in Set<Resource>() }))
            Do(Action.Label.request, over: clients, choices) { client, requested in
                Guard(state.unsat[client].isEmpty && state.alloc[client].isEmpty && !requested.isEmpty)
                state.unsat[client].set(requested)
            }
            let allocate = Do(Action.Label.allocate, over: clients, choices) { client, granted in
                Guard(!granted.isEmpty && granted.isSubset(of: state.unsat[client]))
                Guard(clients.allSatisfy { other in state.alloc[other].intersection(granted).isEmpty })
                state.alloc[client].formUnion(granted)
                state.unsat[client].set(state.unsat[client].subtracting(granted))
            }
            let giveBack = Do(Action.Label.giveBack, over: clients, choices) { client, returned in
                Guard(!returned.isEmpty && returned.isSubset(of: state.alloc[client]))
                state.alloc[client].set(state.alloc[client].subtracting(returned))
            }

            // A Return changes a client's emptiness flag exactly when that client returns everything.
            WeakFairness(giveBack, on: state.alloc[Client.c1].isEmpty)
            WeakFairness(giveBack, on: state.alloc[Client.c2].isEmpty)
            WeakFairness(giveBack, on: state.alloc[Client.c3].isEmpty)
            StrongFairness(eachOf: [allocate])

            Invariant("TypeInvariant") {
                state.unsat.keys == clients
                state.alloc.keys == clients
                clients.allSatisfy { client in
                    state.unsat[client].isSubset(of: resources) && state.alloc[client].isSubset(of: resources)
                }
            }
            Invariant("ResourceMutex") {
                clients.allSatisfy { first in
                    clients.allSatisfy { second in first == second || state.alloc[first].intersection(state.alloc[second]).isEmpty }
                }
            }
            Temporal("ClientsWillReturn", forEach: clients) { client in .leadsTo(state.unsat[client].isEmpty, state.alloc[client].isEmpty) }
            Temporal("ClientsWillObtain", forEach: clients) { client in .all([
                .leadsTo(state.unsat[client].contains(Resource.r1), state.alloc[client].contains(Resource.r1)),
                .leadsTo(state.unsat[client].contains(Resource.r2), state.alloc[client].contains(Resource.r2)),
            ]) }
            Temporal("InfOftenSatisfied", forEach: clients) { client in .alwaysEventually(state.unsat[client].isEmpty) }
        }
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
