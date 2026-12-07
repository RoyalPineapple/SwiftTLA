// A scheduler grants requests for resources and tracks which resources each client holds.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/allocator/SchedulingAllocator.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SchedulingAllocatorModel {
    package enum Client: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case c1, c2, c3
        package static var defaultValue: Self { .c1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Resource: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case r1, r2
        package static var defaultValue: Self { .r1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Clients") @TLADomain(FormalSet<FormalSet<Client>>([FormalSet<Client>([.c1, .c2, .c3])])) package let clients: FormalSet<Client>
        @TLAName("Resources") @TLADomain(FormalSet<FormalSet<Resource>>([FormalSet<Resource>([.r1, .r2])])) package let resources: FormalSet<Resource>
    }

    package struct State {
        package var unsat: FormalDictionary<Client, FormalSet<Resource>>
        package var alloc: FormalDictionary<Client, FormalSet<Resource>>
        package var sched: [Client] = [Client]()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Request") case request(client: Client, requested: FormalSet<Resource>)
        @TLAName("Allocate") case allocate(client: Client, granted: FormalSet<Resource>)
        @TLAName("Return") case giveBack(client: Client, returned: FormalSet<Resource>)
        @TLAName("Schedule") case schedule
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SchedulingAllocator") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.finiteSets)
            Extends(.sequences)
            let clients = config.clients
            let resources = config.resources
            let choices = Subsets(of: resources)
            let state = State.initially(in: scope,
                unsat: .value(FormalDictionary<Client, FormalSet<Resource>>.mapping(over: clients) { _ in FormalSet<Resource>() }),
                alloc: .value(FormalDictionary<Client, FormalSet<Resource>>.mapping(over: clients) { _ in FormalSet<Resource>() }))
            let positions = IntRange(1, through: state.sched.count)
            let waiting = clients.filter { c in !state.unsat[c].isEmpty && !state.sched.contains(c) }

            Do(Action.Label.request, over: clients, choices) { client, requested in
                Guard(state.unsat[client].isEmpty && state.alloc[client].isEmpty && !requested.isEmpty)
                state.unsat[client].set(requested)
            }
            let allocate = Do(Action.Label.allocate, over: clients, choices) { client, granted in
                Guard(!granted.isEmpty && granted.isSubset(of: state.unsat[client]))
                Guard(clients.allSatisfy { other in state.alloc[other].intersection(granted).isEmpty })
                With(positions) { i in
                    Guard(state.sched[i] == client)
                    let earlierRequests = state.sched.prefix(length: i - 1).map { queued in state.unsat[queued] }
                    Guard(earlierRequests.allSatisfy { request in request.intersection(granted).isEmpty })
                    state.sched.set(If(granted == state.unsat[client], then: state.sched.removing(at: i), else: state.sched))
                    state.alloc[client].set(state.alloc[client].union(granted))
                    state.unsat[client].set(state.unsat[client].subtracting(granted))
                }
            }
            let giveBack = Do(Action.Label.giveBack, over: clients, choices) { client, returned in
                Guard(!returned.isEmpty && returned.isSubset(of: state.alloc[client]))
                state.alloc[client].set(state.alloc[client].subtracting(returned))
            }

            let schedule = Do(Action.Label.schedule) {
                Guard(!waiting.isEmpty)
                With(Sequences(of: waiting, lengths: IntRange(waiting.count, through: waiting.count)).filter { order in
                    waiting.allSatisfy { client in order.contains(client) }
                }) { order in
                    state.sched.set(state.sched.concatenating(order))
                }
            }

            // On Return, this flag changes only for a full return with no outstanding request.
            WeakFairness(giveBack, on: state.unsat[Client.c1].isEmpty && state.alloc[Client.c1].isEmpty)
            WeakFairness(giveBack, on: state.unsat[Client.c2].isEmpty && state.alloc[Client.c2].isEmpty)
            WeakFairness(giveBack, on: state.unsat[Client.c3].isEmpty && state.alloc[Client.c3].isEmpty)
            WeakFairness(eachOf: [allocate])
            WeakFairness(schedule)

            Invariant("TypeInvariant") {
                positions.allSatisfy { i in clients.contains(state.sched[i]) }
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
            Invariant("AllocatorInvariant") {
                positions.allSatisfy { i in !state.unsat[state.sched[i]].isEmpty }
                waiting.allSatisfy { client in !state.unsat[client].isEmpty }
                positions.allSatisfy { i in
                    IntRange(1, through: i - 1).allSatisfy { j in state.alloc[state.sched[i]].intersection(state.unsat[state.sched[j]]).isEmpty }
                }
                positions.allSatisfy { i in
                    state.unsat[state.sched[i]].allSatisfy { resource in
                        clients.allSatisfy { client in !state.alloc[client].contains(resource) }
                            || state.sched.prefix(length: i - 1).contains { earlier in
                                state.unsat[earlier].contains(resource) || state.alloc[earlier].contains(resource)
                            }
                            || clients.contains { client in !state.sched.contains(client) && state.alloc[client].contains(resource) }
                    }
                }
            }
            Temporal("ClientsWillReturn", forEach: clients) { client in .leadsTo(state.unsat[client].isEmpty, state.alloc[client].isEmpty) }
            Temporal("ClientsWillObtain", forEach: clients) { client in .all([
                .leadsTo(state.unsat[client].contains(Resource.r1), state.alloc[client].contains(Resource.r1)),
                .leadsTo(state.unsat[client].contains(Resource.r2), state.alloc[client].contains(Resource.r2)),
            ]) }
            Temporal("InfOftenSatisfied", forEach: clients) { client in .alwaysEventually(state.unsat[client].isEmpty) }
            let simple = Instance(of: SimpleAllocatorModel.Machine.self) {
                Bind(\.clients, projecting: clients)
                Bind(\.resources, projecting: resources)
            }
            Refinement("SimpleAllocator", instance: simple) {
                Map(\.unsat, projecting: state.unsat)
                Map(\.alloc, projecting: state.alloc)
            }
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
