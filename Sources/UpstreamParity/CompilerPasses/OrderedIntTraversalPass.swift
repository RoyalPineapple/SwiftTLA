import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct OrderedIntTraversalPass: Sendable {
    package enum Step: String, CaseIterable { case expand }

    package static var spec: TLASpec {
        #spec("OrderedIntTraversalPass") { scope in
            let pending = scope.sharedVar(initial: TupleExpr<Pair<Int, Bool>>())
            let leftChild = scope.sharedVar(initial: 0)
            let rightChild = scope.sharedVar(initial: 0)
            Do(Step.expand) {
                Guard(pending.count > 0)
                Let(pending[pending.count]) { frame in
                    Guard(!frame.second())
                    Assign(pending, to: pending.prefix(length: pending.count - 1)
                        .appending(Pair<Int, Bool>.literal(frame.first(), true.expr))
                        .appending(Pair<Int, Bool>.literal(rightChild, false.expr))
                        .appending(Pair<Int, Bool>.literal(leftChild, false.expr)))
                }
            }
        }
    }
}

/// Candidate certificate driver, separate from the frozen expansion seed above.
@TLAModel
package struct OrderedIntCertificatePass: Sendable {
    package enum Step: String, CaseIterable {
        case allocateLeaf, allocateAdd, beginTraversal, expand, emitLeaf, emitAdd, finish
    }

    package static var spec: TLASpec {
        #spec("OrderedIntCertificatePass") { scope in
            let kinds = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(1, through: 3)))
            let first = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(0, through: kinds.count)))
            let second = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(0, through: kinds.count)))
            let high = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(-32768, through: 32767)))
            let middleHigh = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(0, through: 65535)))
            let middleLow = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(0, through: 65535)))
            let low = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(0, through: 65535)))
            let terms = scope.sharedVar(initial: [1])
            let source = scope.sharedVar(initial: TupleExpr<Quintuple<Int, Int, Int, Int, Int>>())
            let pending = scope.sharedVar(initial: TupleExpr<Pair<Int, Bool>>())
            let nodes = scope.sharedVar(initial: TupleExpr<Quintuple<Int, Int, Int, Int, Int>>())
            let origins = scope.sharedVar(initial: [Int]())
            let indices = scope.sharedVar(initial: [Int]())
            let completed = scope.sharedVar(initial: [Int]())
            let phase = scope.sharedVar(initial: 0)

            Do(Step.allocateLeaf) {
                Guard(phase == 0 && source.count < terms.count)
                Guard(kinds.count == first.count && kinds.count == second.count)
                Guard(kinds.count == high.count && kinds.count == middleHigh.count)
                Guard(kinds.count == middleLow.count && kinds.count == low.count)
                Let(terms[source.count + 1]) { term in
                    Let(kinds[term]) { kind in
                        Guard(kind == 1 || kind == 2)
                        Assign(source, to: source.appending(If(kind == 1,
                            then: Quintuple<Int, Int, Int, Int, Int>.literal(
                                kind, high[term], middleHigh[term], middleLow[term], low[term]),
                            else: Quintuple<Int, Int, Int, Int, Int>.literal(kind, first[term], 0.expr, 0.expr, 0.expr))))
                        Assign(indices, to: indices.appending(0))
                    }
                }
            }
            Do(Step.allocateAdd) {
                Guard(phase == 0 && source.count < terms.count)
                Let(terms[source.count + 1]) { term in
                    Guard(kinds[term] == 3)
                    Guard(first[term] > term && second[term] > term)
                    Let(terms.count + 1) { left in
                        Assign(terms, to: terms.appending(first[term]).appending(second[term]))
                        Assign(source, to: source.appending(
                            Quintuple<Int, Int, Int, Int, Int>.literal(3.expr, left, left + 1, 0.expr, 0.expr)))
                        Assign(indices, to: indices.appending(0))
                    }
                }
            }
            Do(Step.beginTraversal) {
                Guard(phase == 0 && source.count == terms.count)
                Assign(pending, to: TupleExpr<Pair<Int, Bool>>.literal(Pair(first: 1, second: false)))
                Assign(phase, to: 1)
            }
            Do(Step.expand) {
                Guard(phase == 1 && pending.count > 0)
                Let(pending[pending.count]) { frame in
                    Guard(!frame.second())
                    Let(source[frame.first()]) { node in
                        Guard(node.first() == 3)
                        Assign(pending, to: pending.prefix(length: pending.count - 1)
                            .appending(Pair<Int, Bool>.literal(frame.first(), true.expr))
                            .appending(Pair<Int, Bool>.literal(node.third(), false.expr))
                            .appending(Pair<Int, Bool>.literal(node.second(), false.expr)))
                    }
                }
            }
            Do(Step.emitLeaf) {
                Guard(phase == 1 && pending.count > 0)
                Let(pending[pending.count]) { frame in
                    Guard(!frame.second())
                    Let(frame.first()) { origin in
                        Let(source[origin]) { node in
                            Guard(node.first() == 1 || node.first() == 2)
                            Guard(indices[origin] == 0)
                            Let(nodes.count + 1) { index in
                                Assign(pending, to: pending.prefix(length: pending.count - 1))
                                Assign(indices, to: SequenceMapping(length: indices.count) { slot in
                                    If(slot == origin, then: index, else: indices[slot])
                                })
                                Assign(nodes, to: nodes.appending(node))
                                Assign(origins, to: origins.appending(origin))
                                Assign(completed, to: completed.appending(origin))
                            }
                        }
                    }
                }
            }
            Do(Step.emitAdd) {
                Guard(phase == 1 && pending.count > 0)
                Let(pending[pending.count]) { frame in
                    Guard(frame.second() && completed.count >= 2)
                    Let(frame.first()) { origin in
                        Let(source[origin]) { node in
                            Guard(node.first() == 3 && indices[origin] == 0)
                            Guard(completed[completed.count - 1] == node.second())
                            Guard(completed[completed.count] == node.third())
                            Let(indices[node.second()]) { left in
                                Let(indices[node.third()]) { right in
                                    Guard(left > 0 && right > 0)
                                    Let(nodes.count + 1) { index in
                                        Assign(pending, to: pending.prefix(length: pending.count - 1))
                                        Assign(indices, to: SequenceMapping(length: indices.count) { slot in
                                            If(slot == origin, then: index, else: indices[slot])
                                        })
                                        Assign(nodes, to: nodes.appending(
                                            Quintuple<Int, Int, Int, Int, Int>.literal(3.expr, left, right, 0.expr, 0.expr)))
                                        Assign(origins, to: origins.appending(origin))
                                        Assign(completed, to: completed.prefix(length: completed.count - 2)
                                            .appending(origin))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Do(Step.finish) {
                Guard(phase == 1 && pending.count == 0)
                Guard(completed == [1])
                Guard(origins.count == source.count && indices.count == source.count)
                Guard(!indices.contains(0))
                Assign(phase, to: 2)
            }
        }
    }

    package static func certificate(_ root: StateExpr, reads: Set<String>) throws
        -> (certificate: StraightLineAssignmentCheck.OrderedIntCertificate, configuration: Configuration)? {
        guard let input = StraightLineAssignmentCheck.OrderedIntDriverInput(root, reads: reads)
        else { return nil }
        let configuration = try Configuration(kinds: input.kinds, first: input.first, second: input.second,
            high: input.high, middleHigh: input.middleHigh, middleLow: input.middleLow, low: input.low)
        var machine = try makeMachine(configuration: configuration)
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
