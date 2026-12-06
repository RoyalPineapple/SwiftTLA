// Messages spread from a root through a network to build a spanning tree.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/spanning/spanning.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SpanningModel {
    package enum MissingParent: String, CaseIterable, FiniteTLAValueDomain {
        case none = "NoPrnt"
        package static var defaultValue: Self { .none }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package typealias Parent = OneOf<Int, MissingParent>
    package struct State {
        package var prnt: [Int: Parent]
        package var rpt: [Int: Bool]
        package var msg: Set<Pair<Int, Int>> = Set<Pair<Int, Int>>()
    }

    package enum Action: String, CaseIterable, Sendable {
        case takeSpanningTreeStep = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Spanning") { (scope: SpecificationScope) in
            Extends(.integers)
            let Proc = scope.parameter(as: Set<Int>.self, in: Subsets(of: Set<Int>([1, 2, 3])))
            let NoPrnt = scope.parameter(as: MissingParent.self, in: Set<MissingParent>([.none]))
            let root = scope.parameter(as: Int.self, in: Proc)
            let pairs = Proc.flatMapping { (source: WithValue<Int>) in
                Proc.mapping { (destination: WithValue<Int>) in Pair<Int, Int>.literal(source, destination) }
            }
            let nbrs = scope.parameter(as: Set<Pair<Int, Int>>.self, in: Subsets(of: pairs))
            Assume(nbrs.isSubset(of: pairs))
            let missing = Parent.second(NoPrnt)
            let state = State.initially(in: scope,
                prnt: .value(Dictionary<Int, Parent>.mapping(over: Proc) { _ in missing }),
                rpt: .value(Dictionary<Int, Bool>.mapping(over: Proc) { _ in false }))

            Do(Action.takeSpanningTreeStep) {
                With(Proc, Proc) { node, candidateParent in
                    let incomingMessage = Pair<Int, Int>.literal(candidateParent, node)
                    If(node != root && state.prnt[node] == missing && state.msg.contains(incomingMessage)) {
                        state.prnt[node].set(Parent.first(candidateParent))
                    } else: {
                        Either {
                            When(node == root || state.prnt[node] != missing) {
                                With(Proc) { destination in
                                    let link = Pair<Int, Int>.literal(node, destination)
                                    Guard(nbrs.contains(link) && !state.msg.contains(link))
                                    state.msg.insert(link)
                                }
                            }
                            When(state.prnt[node] != missing && !state.rpt[node]) { state.rpt[node].set(true) }
                            When(true) { Skip() }
                        }
                    }
                }
            }
            WeakFairnessNext()

            Invariant("TypeOK") {
                Proc.allSatisfy { node in
                    state.prnt[node] == missing || Proc.contains { parent in
                        state.prnt[node] == Parent.first(parent) && nbrs.contains(Pair<Int, Int>.literal(node, parent))
                    }
                }
                Functions(from: Proc, to: Bool.all).contains(state.rpt)
                state.msg.isSubset(of: pairs)
            }
            Invariant("SntMsg") {
                Proc.allSatisfy { node in
                    node == root || state.prnt[node] != missing
                        || Proc.allSatisfy { destination in !state.msg.contains(Pair<Int, Int>.literal(node, destination)) }
                }
            }
        }
    }
}

package enum SpanningChecks {
    package typealias Run = SpanningModel.Machine.ValidationScenario

    package static var broadcast: Run {
        get throws {
            try .run("broadcast",
                     configuration: .init(Proc: [1, 2, 3], NoPrnt: .none, root: 1, nbrs: Set<Pair<Int, Int>>([Pair<Int, Int>(first: 1, second: 2), Pair<Int, Int>(first: 1, second: 3)])),
                     checking: [.SntMsg],
                     expectingViolations: [.TypeOK])
        }
    }
}
