import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum OrderedIntTraversalPass: Sendable {
    package struct State {
        package var pending: [Pair<Int, Bool>] = []
        package var leftChild: Int = 0
        package var rightChild: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case expand
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedIntTraversalPass") { state in
            Do(Action.expand) {
                Guard(state.pending.count > 0)
                Let(state.pending[state.pending.count]) { frame in
                    Guard(!frame.second())
                    Assign(state.pending, to: state.pending.prefix(length: state.pending.count - 1)
                        .appending(Pair<Int, Bool>.literal(frame.first(), true.expr))
                        .appending(Pair<Int, Bool>.literal(state.rightChild, false.expr))
                        .appending(Pair<Int, Bool>.literal(state.leftChild, false.expr)))
                }
            }
        }
    }
}

/// Candidate certificate driver, separate from the frozen expansion seed above.
@TLAModel
package enum OrderedIntCertificatePass: Sendable {
    package struct Configuration {
        @TLADomain(Sequences(of: IntRange(1, through: 3))) package let kinds: [Int]
        @TLADomain(from: \Configuration.kinds, { kinds in Sequences(of: IntRange(0, through: kinds.count)) }) package let first: [Int]
        @TLADomain(from: \Configuration.kinds, { kinds in Sequences(of: IntRange(0, through: kinds.count)) }) package let second: [Int]
        @TLADomain(Sequences(of: IntRange(-32768, through: 32767))) package let high: [Int]
        @TLADomain(Sequences(of: IntRange(0, through: 65535))) package let middleHigh: [Int]
        @TLADomain(Sequences(of: IntRange(0, through: 65535))) package let middleLow: [Int]
        @TLADomain(Sequences(of: IntRange(0, through: 65535))) package let low: [Int]
    }

    package struct State {
        package var terms: [Int] = [1]
        package var source: [Quintuple<Int, Int, Int, Int, Int>]
        package var pending: [Pair<Int, Bool>]
        package var nodes: [Quintuple<Int, Int, Int, Int, Int>]
        package var origins: [Int] = [Int]()
        package var indices: [Int] = [Int]()
        package var completed: [Int] = [Int]()
        package var phase: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case allocateLeaf
        case allocateAdd
        case beginTraversal
        case expand
        case emitLeaf
        case emitAdd
        case finish
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "OrderedIntCertificatePass") { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                source: .value([Quintuple<Int, Int, Int, Int, Int>]()),
                pending: .value([Pair<Int, Bool>]()),
                nodes: .value([Quintuple<Int, Int, Int, Int, Int>]()))

            Do(Action.allocateLeaf) {
                Guard(state.phase == 0 && state.source.count < state.terms.count)
                Guard(config.kinds.count == config.first.count && config.kinds.count == config.second.count)
                Guard(config.kinds.count == config.high.count && config.kinds.count == config.middleHigh.count)
                Guard(config.kinds.count == config.middleLow.count && config.kinds.count == config.low.count)
                Let(state.terms[state.source.count + 1]) { term in
                    Let(config.kinds[term]) { kind in
                        Guard(kind == 1 || kind == 2)
                        Assign(state.source, to: state.source.appending(If(kind == 1,
                            then: Quintuple<Int, Int, Int, Int, Int>.literal(
                                kind, config.high[term], config.middleHigh[term], config.middleLow[term], config.low[term]),
                            else: Quintuple<Int, Int, Int, Int, Int>.literal(kind, config.first[term], 0.expr, 0.expr, 0.expr))))
                        Assign(state.indices, to: state.indices.appending(0))
                    }
                }
            }
            Do(Action.allocateAdd) {
                Guard(state.phase == 0 && state.source.count < state.terms.count)
                Let(state.terms[state.source.count + 1]) { term in
                    Guard(config.kinds[term] == 3)
                    Guard(config.first[term] > term && config.second[term] > term)
                    Let(state.terms.count + 1) { left in
                        Assign(state.terms, to: state.terms.appending(config.first[term]).appending(config.second[term]))
                        Assign(state.source, to: state.source.appending(
                            Quintuple<Int, Int, Int, Int, Int>.literal(3.expr, left, left + 1, 0.expr, 0.expr)))
                        Assign(state.indices, to: state.indices.appending(0))
                    }
                }
            }
            Do(Action.beginTraversal) {
                Guard(state.phase == 0 && state.source.count == state.terms.count)
                Assign(state.pending, to: [Pair(first: 1, second: false)])
                Assign(state.phase, to: 1)
            }
            Do(Action.expand) {
                Guard(state.phase == 1 && state.pending.count > 0)
                Let(state.pending[state.pending.count]) { frame in
                    Guard(!frame.second())
                    Let(state.source[frame.first()]) { node in
                        Guard(node.first() == 3)
                        Assign(state.pending, to: state.pending.prefix(length: state.pending.count - 1)
                            .appending(Pair<Int, Bool>.literal(frame.first(), true.expr))
                            .appending(Pair<Int, Bool>.literal(node.third(), false.expr))
                            .appending(Pair<Int, Bool>.literal(node.second(), false.expr)))
                    }
                }
            }
            Do(Action.emitLeaf) {
                Guard(state.phase == 1 && state.pending.count > 0)
                Let(state.pending[state.pending.count]) { frame in
                    Guard(!frame.second())
                    Let(frame.first()) { origin in
                        Let(state.source[origin]) { node in
                            Guard(node.first() == 1 || node.first() == 2)
                            Guard(state.indices[origin] == 0)
                            Let(state.nodes.count + 1) { index in
                                Assign(state.pending, to: state.pending.prefix(length: state.pending.count - 1))
                                Assign(state.indices, to: SequenceMapping(length: state.indices.count) { slot in
                                    If(slot == origin, then: index, else: state.indices[slot])
                                })
                                Assign(state.nodes, to: state.nodes.appending(node))
                                Assign(state.origins, to: state.origins.appending(origin))
                                Assign(state.completed, to: state.completed.appending(origin))
                            }
                        }
                    }
                }
            }
            Do(Action.emitAdd) {
                Guard(state.phase == 1 && state.pending.count > 0)
                Let(state.pending[state.pending.count]) { frame in
                    Guard(frame.second() && state.completed.count >= 2)
                    Let(frame.first()) { origin in
                        Let(state.source[origin]) { node in
                            Guard(node.first() == 3 && state.indices[origin] == 0)
                            Guard(state.completed[state.completed.count - 1] == node.second())
                            Guard(state.completed[state.completed.count] == node.third())
                            Let(state.indices[node.second()]) { left in
                                Let(state.indices[node.third()]) { right in
                                    Guard(left > 0 && right > 0)
                                    Let(state.nodes.count + 1) { index in
                                        Assign(state.pending, to: state.pending.prefix(length: state.pending.count - 1))
                                        Assign(state.indices, to: SequenceMapping(length: state.indices.count) { slot in
                                            If(slot == origin, then: index, else: state.indices[slot])
                                        })
                                        Assign(state.nodes, to: state.nodes.appending(
                                            Quintuple<Int, Int, Int, Int, Int>.literal(3.expr, left, right, 0.expr, 0.expr)))
                                        Assign(state.origins, to: state.origins.appending(origin))
                                        Assign(state.completed, to: state.completed.prefix(length: state.completed.count - 2)
                                            .appending(origin))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Do(Action.finish) {
                Guard(state.phase == 1 && state.pending.count == 0)
                Guard(state.completed == [1])
                Guard(state.origins.count == state.source.count && state.indices.count == state.source.count)
                Guard(!state.indices.contains(0))
                Assign(state.phase, to: 2)
            }
        }
    }

    package static func certificate(_ root: StateExpr, reads: Set<String>) throws
        -> (certificate: StraightLineAssignmentCheck.OrderedIntCertificate, configuration: Configuration)? {
        guard let input = StraightLineAssignmentCheck.OrderedIntDriverInput(root, reads: reads)
        else { return nil }
        let configuration = try Configuration(kinds: input.kinds, first: input.first, second: input.second,
            high: input.high, middleHigh: input.middleHigh, middleLow: input.middleLow, low: input.low)
        var machine = try Machine.makeMachine(configuration: configuration)
        while machine.state.phase != 2 {
            let actions = try machine.enabledActions()
            guard actions.count == 1, let action = actions.first else { return nil }
            try machine.send(action)
        }
        let result = machine.state
        guard let certificate = input.certificate(source: result.source, nodes: result.nodes,
            origins: result.origins, indices: result.indices) else { return nil }
        return (certificate, configuration)
    }
}
