// A scheduler grants requests for resources and tracks which resources each client holds.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/allocator/SchedulingAllocator.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SchedulingAllocatorModel {
    package enum Client: String, CaseIterable, FiniteTLAValueDomain {
        case c1, c2, c3
        package static var defaultValue: Self { .c1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Resource: String, CaseIterable, FiniteTLAValueDomain {
        case r1, r2
        package static var defaultValue: Self { .r1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    private enum Step: String, CaseIterable {
        case request = "Request", allocate = "Allocate", giveBack = "Return", schedule = "Schedule"
    }

    package static var spec: TLASpec {
        #spec("SchedulingAllocator") { scope in
            Extends(.finiteSets)
            Extends(.sequences)
            let clients = scope.parameter(tlaName: "Clients", as: Set<Client>.self, in: Set<Set<Client>>([Set([.c1, .c2, .c3])]))
            let resources = scope.parameter(tlaName: "Resources", as: Set<Resource>.self, in: Set<Set<Resource>>([Set([.r1, .r2])]))
            let choices = Subsets(of: resources)
            let unsat = scope.sharedVar(initial: Dictionary<Client, Set<Resource>>.mapping(over: clients) { _ in Set<Resource>() })
            let alloc = scope.sharedVar(initial: Dictionary<Client, Set<Resource>>.mapping(over: clients) { _ in Set<Resource>() })
            let sched = scope.sharedVar(initial: [Client]())
            let positions = IntRange(1, through: sched.count)
            let waiting = clients.filter { c in !unsat[c].isEmpty && !sched.contains(c) }

            Do(Step.request, over: clients, choices) { client, requested in
                Guard(unsat[client].isEmpty && alloc[client].isEmpty && !requested.isEmpty)
                unsat[client].set(requested)
            }
            let allocate = Do(Step.allocate, over: clients, choices) { client, granted in
                Guard(!granted.isEmpty && granted.isSubset(of: unsat[client]))
                Guard(clients.allSatisfy { other in alloc[other].intersection(granted).isEmpty })
                With(positions) { i in
                    Guard(sched[i] == client)
                    let earlierRequests = sched.prefix(length: i - 1).map { queued in unsat[queued] }
                    Guard(earlierRequests.allSatisfy { request in request.intersection(granted).isEmpty })
                    sched.set(If(granted == unsat[client], then: sched.removing(at: i), else: sched))
                    alloc[client].set(alloc[client].union(granted))
                    unsat[client].set(unsat[client].subtracting(granted))
                }
            }
            let giveBack = Do(Step.giveBack, over: clients, choices) { client, returned in
                Guard(!returned.isEmpty && returned.isSubset(of: alloc[client]))
                alloc[client].set(alloc[client].subtracting(returned))
            }

            let schedule = Do(Step.schedule) {
                Guard(!waiting.isEmpty)
                With(Sequences(of: waiting, lengths: IntRange(waiting.count, through: waiting.count)).filter { order in
                    waiting.allSatisfy { client in order.contains(client) }
                }) { order in
                    sched.set(sched.concatenating(order))
                }
            }

            // On Return, this flag changes only for a full return with no outstanding request.
            WeakFairness(giveBack, on: unsat[Client.c1].isEmpty && alloc[Client.c1].isEmpty)
            WeakFairness(giveBack, on: unsat[Client.c2].isEmpty && alloc[Client.c2].isEmpty)
            WeakFairness(giveBack, on: unsat[Client.c3].isEmpty && alloc[Client.c3].isEmpty)
            WeakFairness(eachOf: [allocate])
            WeakFairness(schedule)

            Invariant("TypeInvariant") {
                positions.allSatisfy { i in clients.contains(sched[i]) }
                unsat.keys == clients
                alloc.keys == clients
                clients.allSatisfy { client in
                    unsat[client].isSubset(of: resources) && alloc[client].isSubset(of: resources)
                }
            }
            Invariant("ResourceMutex") {
                clients.allSatisfy { first in
                    clients.allSatisfy { second in first == second || alloc[first].intersection(alloc[second]).isEmpty }
                }
            }
            Invariant("AllocatorInvariant") {
                positions.allSatisfy { i in !unsat[sched[i]].isEmpty }
                waiting.allSatisfy { client in !unsat[client].isEmpty }
                positions.allSatisfy { i in
                    IntRange(1, through: i - 1).allSatisfy { j in alloc[sched[i]].intersection(unsat[sched[j]]).isEmpty }
                }
                positions.allSatisfy { i in
                    unsat[sched[i]].allSatisfy { resource in
                        clients.allSatisfy { client in !alloc[client].contains(resource) }
                            || sched.prefix(length: i - 1).contains { earlier in
                                unsat[earlier].contains(resource) || alloc[earlier].contains(resource)
                            }
                            || clients.contains { client in !sched.contains(client) && alloc[client].contains(resource) }
                    }
                }
            }
            let ClientsWillReturn = Temporal(forEach: clients) { client in .leadsTo(unsat[client].isEmpty, alloc[client].isEmpty) }
            let ClientsWillObtain = Temporal(forEach: clients) { client in .all([
                .leadsTo(unsat[client].contains(Resource.r1), alloc[client].contains(Resource.r1)),
                .leadsTo(unsat[client].contains(Resource.r2), alloc[client].contains(Resource.r2)),
            ]) }
            let InfOftenSatisfied = Temporal(forEach: clients) { client in .alwaysEventually(unsat[client].isEmpty) }
            let simple = Instance(of: SimpleAllocatorModel.Machine.self) {
                Bind(\.clients, projecting: clients)
                Bind(\.resources, projecting: resources)
            }
            let SimpleAllocator = Refinement(instance: simple) {
                Map(\.unsat, projecting: unsat)
                Map(\.alloc, projecting: alloc)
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
