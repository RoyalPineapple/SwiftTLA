// The request, search and split phases expose the same twelve state fields as the published B-tree.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/btree/MCbtree.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BoundedBTree {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case absent = "nil", missing, x, y, z, ready
        case get = "get_value", find = "find_leaf_to_add", which = "which_to_split", add = "add_to_leaf"
        case splitLeaf = "split_leaf", splitInner = "split_inner", rootLeaf = "split_root_leaf"
        case rootInner = "split_root_inner", update = "update_leaf"
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
        package static var defaultValue: Self { .absent }
    }
    package typealias Index = Pair<Int,Int>
    package typealias Node = OneOf<Int,Atom>
    package typealias Entry = OneOf<Int,Atom>
    package typealias Arguments = [Entry]
    package typealias Argument = OneOf<Arguments,Atom>
    package typealias Reply = OneOf<FormalString,Atom>
    package struct Configuration {
        @TLAName("MaxKey") package let maxKey: Int
        @TLAName("MaxNode") package let maxNode: Int
        @TLAName("MaxOccupancy") package let capacity: Int
        @TLAName("Vals") @TLADomain(Subsets(of:Atom.all.assuming(FormalSet<Atom>.self))) package let values: FormalSet<Atom>
    }

    package struct State {
        package var isLeaf: [Int: Bool]
        package var keysOf: [Int: Set<Int>]
        package var childOf: [Index: Node]
        package var lastOf: [Int: Node]
        package var valOf: [Index: Atom]
        package var root: Int
        package var focus: Node
        package var toSplit: [Int]
        package var op: Reply
        package var args: Argument
        package var ret: Reply
        package var state: Atom = Atom.ready
    }

    package enum Action: Hashable, Sendable {
        @TLAName("GetReq") case get(k: Int)
        @TLAName("InsertReq") case insert(k: Int, v: Atom)
        @TLAName("UpdateReq") case update(k: Int, v: Atom)
        @TLAName("GetValue") case read
        @TLAName("UpdateLeaf") case replace
        @TLAName("FindLeafToAdd") case find
        @TLAName("WhichToSplit") case split
        @TLAName("AddToLeaf") case add
        @TLAName("SplitLeaf") case leaf
        @TLAName("SplitRootLeaf") case rootLeaf
        @TLAName("SplitRootInner") case rootInner
    }
    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCbtree") { (scope: SpecificationScope, config: Configuration.Fields) in
            let maxKey = config.maxKey
            let maxNode = config.maxNode
            let capacity = config.capacity
            let values = config.values
            let keys = IntRange(1,through:maxKey)
            let nodes = IntRange(1,through:maxNode)
            let indices = nodes.flatMapping { n in keys.mapping { k in Pair.literal(n, k).assuming(Index.self) } }
            let noNode: Node = Node.second(Atom.absent)
            let noReply: Reply = Reply.second(Atom.absent)
            let machineState = State.initially(in: scope,
                isLeaf: .value(Dictionary<Int,Bool>.mapping(over:nodes) { _ in true }),
                keysOf: .value(Dictionary<Int,Set<Int>>.mapping(over:nodes) { _ in Set<Int>() }),
                childOf: .value(Dictionary<Index,Node>.mapping(over:indices) { _ in noNode }),
                lastOf: .value(Dictionary<Int,Node>.mapping(over:nodes) { _ in noNode }),
                valOf: .value(Dictionary<Index,Atom>.mapping(over:indices) { _ in Atom.absent }),
                root: .value(Select(from: nodes.filter { n in State.initial(\.isLeaf)[n] && State.initial(\.keysOf)[n].isEmpty }) { _ in true }),
                focus: .value(noNode),
                toSplit: .value([Int]()),
                op: .value(noReply),
                args: .value(Argument.second(Expr<Atom>(.absent))),
                ret: .value(noReply))
            let free = nodes.filter { n in machineState.isLeaf[n] && machineState.keysOf[n].isEmpty }

            FormalDefinition("ClosestLarger", taking: Set<Int>.self, Int.self) { keys, key -> Expr<Int> in
                Select(from: keys) { i in i > key && keys.allSatisfy { j in j <= key || i <= j } }
            }
            FormalDefinition("ChildNodeFor", taking: Int.self, Int.self) { n, key -> Expr<Int> in
                If(machineState.keysOf[n].contains { j in j > key },
                   then: machineState.childOf[Pair<Int, Int>.literal(n, FormalCall(as: Int.self, "ClosestLarger", machineState.keysOf[n], key))],
                   else: machineState.lastOf[n]).assuming(Int.self)
            }
            FormalDefinition("FindLeafNode", taking:Int.self) { key -> Expr<Int> in
                LetRec("Walk",over:nodes,taking:Int.self,{ walk,n in
                    If(machineState.isLeaf[n],then:n,else:walk(FormalCall(as:Int.self,"ChildNodeFor",n,key)))
                },in:{ walk in walk(machineState.root) })
            }
            FormalDefinition("ParentOf",taking:Int.self) { n -> Expr<Int> in
                Select(from:nodes) { p in machineState.lastOf[p] == Node.first(n) || keys.contains { k in machineState.childOf[Pair.literal(p,k)] == Node.first(n) } }
            }
            let get = Do(Action.Label.get,over:keys) { k in
                Guard(machineState.state == Atom.ready)
                machineState.op.set(Reply.first("get")); machineState.args.set(Argument.first([Entry]().appending(Entry.first(k))))
                machineState.ret.set(noReply); machineState.state.set(Atom.get)
            }
            WeakFairness(get,on:machineState.op)
            Do(Action.Label.insert, over: keys, values) { k, v in
                Guard(machineState.state == Atom.ready)
                machineState.op.set(Reply.first("insert")); machineState.args.set(Argument.first(Pair<Int, Atom>.literal(k, v).assuming(Arguments.self)))
                machineState.ret.set(noReply); machineState.state.set(Atom.find)
            }
            Do(Action.Label.update, over: keys, values) { k, v in
                Guard(machineState.state == Atom.ready)
                machineState.op.set(Reply.first("update")); machineState.args.set(Argument.first(Pair<Int, Atom>.literal(k, v).assuming(Arguments.self)))
                machineState.ret.set(noReply); machineState.focus.set(Node.first(FormalCall(as:Int.self,"FindLeafNode",k))); machineState.state.set(Atom.update)
            }
            Do(Action.Label.read,when:machineState.state == Atom.get) {
                let k = machineState.args.assuming(Arguments.self)[1].assuming(Int.self)
                let leaf = FormalCall(as:Int.self,"FindLeafNode",k)
                machineState.ret.set(Reply.second(If(machineState.keysOf[leaf].contains(k),then:machineState.valOf[Pair.literal(leaf,k)],else:Atom.missing)))
                machineState.state.set(Atom.ready)
            }
            Do(Action.Label.replace,when:machineState.state == Atom.update) {
                let k = machineState.args.assuming(Arguments.self)[1].assuming(Int.self)
                let n = machineState.focus.assuming(Int.self)
                If(machineState.keysOf[n].contains(k)) {
                    machineState.valOf[Pair.literal(n,k)].set(machineState.args.assuming(Arguments.self)[2].assuming(Atom.self)); machineState.ret.set(Reply.first("ok"))
                } else: { machineState.ret.set(Reply.first("error")) }
                machineState.focus.set(noNode); machineState.state.set(Atom.ready)
            }
            Do(Action.Label.find,when:machineState.state == Atom.find) {
                let n = FormalCall(as:Int.self,"FindLeafNode",machineState.args.assuming(Arguments.self)[1].assuming(Int.self))
                machineState.focus.set(Node.first(n))
                machineState.toSplit.set(If(machineState.keysOf[n].count == capacity,then:[Int]().appending(n),else:[Int]()))
                machineState.state.set(If(machineState.keysOf[n].count == capacity,then:Atom.which,else:Atom.add))
            }
            Do(Action.Label.split,when:machineState.state == Atom.which) {
                Let(machineState.toSplit.head()) { n in
                    If(n == machineState.root) { machineState.state.set(If(machineState.isLeaf[n],then:Atom.rootLeaf,else:Atom.rootInner)) }
                    else: {
                        let parent = FormalCall(as:Int.self,"ParentOf",n)
                        If(machineState.keysOf[parent].count == capacity) { machineState.toSplit.set(machineState.toSplit.prepending(parent)) }
                        else: { machineState.state.set(If(machineState.isLeaf[n],then:Atom.splitLeaf,else:Atom.splitInner)) }
                    }
                }
            }
            Do(Action.Label.add,when:machineState.state == Atom.add) {
                let k = machineState.args.assuming(Arguments.self)[1].assuming(Int.self)
                let n = machineState.focus.assuming(Int.self)
                If(!machineState.keysOf[n].contains(k)) {
                    machineState.valOf[Pair.literal(n,k)].set(machineState.args.assuming(Arguments.self)[2].assuming(Atom.self))
                    machineState.keysOf[n].insert(k); machineState.ret.set(Reply.first("ok"))
                } else: { machineState.ret.set(Reply.first("error")) }
                machineState.state.set(Atom.ready)
            }
            FormalDefinition("PivotOf",taking:Set<Int>.self) { ks -> Expr<Int> in
                Select(from:ks) { k in
                    ks.filter { x in x < k }.count == ks.count.integerDivided(by: 2)
                }
            }
            // Pin source values before mutating the tree. SplitRootInner keeps focus and valOf.
            Do(Action.Label.leaf,when:machineState.state == Atom.splitLeaf) {
                let left = machineState.toSplit.head()
                let right = Select(from:free) { _ in true }
                let parent = FormalCall(as:Int.self,"ParentOf",left)
                Let(machineState.keysOf[left]) { oldKeys in
                    let pivot = FormalCall(as:Int.self,"PivotOf",oldKeys)
                    Let(machineState.childOf) { oldChildren in
                        Let(machineState.valOf) { oldValues in
                            let wasLast = machineState.lastOf[parent] == Node.first(left)
                            let parentKey = If(wasLast,then:pivot,else:Select(from:machineState.keysOf[parent]) { k in oldChildren[Pair.literal(parent,k)] == Node.first(left) })
                            If(wasLast) { machineState.lastOf[parent].set(Node.first(right)) }
                            else: { machineState.childOf[Pair.literal(parent,parentKey)].set(Node.first(right)) }
                            machineState.isLeaf[right].set(true)
                            machineState.keysOf[parent].insert(pivot)
                            machineState.keysOf[left].set(oldKeys.filter { k in k < pivot })
                            machineState.keysOf[right].set(oldKeys.filter { k in k >= pivot })
                            machineState.childOf[Pair.literal(parent,pivot)].set(Node.first(left))
                            machineState.valOf.set(Dictionary<Index,Atom>.mapping(over:indices) { i in
                                let n = i.first()
                                let k = i.second()
                                return If(oldKeys.contains(k) && k >= pivot && n == left,then:Atom.absent,else:
                                    If(oldKeys.contains(k) && k >= pivot && n == right,then:oldValues[Pair.literal(left,k)],else:oldValues[i]))
                            })
                            machineState.focus.set(Node.first(If(machineState.args.assuming(Arguments.self)[1].assuming(Int.self) < pivot,then:left,else:right)))
                            machineState.state.set(Atom.add)
                        }
                    }
                }
            }
            Do(Action.Label.rootLeaf,when:machineState.state == Atom.rootLeaf) {
                let left = machineState.toSplit.head()
                let right = Select(from:free) { _ in true }
                let parent = Select(from:free.removing(right)) { _ in true }
                Let(machineState.keysOf[left]) { oldKeys in
                    let pivot = FormalCall(as:Int.self,"PivotOf",oldKeys)
                    Let(machineState.childOf) { oldChildren in
                        Let(machineState.valOf) { oldValues in
                            machineState.root.set(parent)
                            machineState.isLeaf[parent].set(false)
                            machineState.lastOf[parent].set(Node.first(right))
                            machineState.isLeaf[right].set(true)
                            machineState.keysOf[parent].insert(pivot)
                            machineState.keysOf[left].set(oldKeys.filter { k in k < pivot })
                            machineState.keysOf[right].set(oldKeys.filter { k in k >= pivot })
                            machineState.childOf[Pair.literal(parent,pivot)].set(Node.first(left))
                            machineState.valOf.set(Dictionary<Index,Atom>.mapping(over:indices) { i in
                                let n = i.first()
                                let k = i.second()
                                return If(oldKeys.contains(k) && k >= pivot && n == left,then:Atom.absent,else:
                                    If(oldKeys.contains(k) && k >= pivot && n == right,then:oldValues[Pair.literal(left,k)],else:oldValues[i]))
                            })
                            machineState.focus.set(Node.first(If(machineState.args.assuming(Arguments.self)[1].assuming(Int.self) < pivot,then:left,else:right)))
                            machineState.state.set(Atom.add)
                        }
                    }
                }
            }
            Do(Action.Label.rootInner,when:machineState.state == Atom.rootInner) {
                let left = machineState.toSplit.head()
                let right = Select(from:free) { _ in true }
                let parent = Select(from:free.removing(right)) { _ in true }
                Let(machineState.keysOf[left]) { oldKeys in
                    let pivot = FormalCall(as:Int.self,"PivotOf",oldKeys)
                    Let(machineState.childOf) { oldChildren in
                        Let(machineState.lastOf[left]) { oldLast in
                            machineState.root.set(parent)
                            machineState.isLeaf[parent].set(false)
                            machineState.lastOf[parent].set(Node.first(right))
                            machineState.isLeaf[right].set(false)
                            machineState.keysOf[parent].insert(pivot)
                            machineState.keysOf[left].set(oldKeys.filter { k in k < pivot })
                            machineState.keysOf[right].set(oldKeys.filter { k in k > pivot })
                            machineState.childOf.set(Dictionary<Index,Node>.mapping(over:indices) { i in
                                let n = i.first()
                                let k = i.second()
                                return If(n == parent && k == pivot,then:Node.first(left),else:
                                    If(oldKeys.contains(k) && k > pivot && n == left,then:noNode,else:
                                        If(oldKeys.contains(k) && k > pivot && n == right,then:oldChildren[Pair.literal(left,k)],else:oldChildren[i])))
                            })
                            machineState.lastOf[left].set(oldChildren[Pair.literal(left,pivot)]); machineState.lastOf[right].set(oldLast)
                            machineState.toSplit.set([Int]())
                            machineState.state.set(Atom.add)
                        }
                    }
                }
            }
            let leaves = nodes.filter { n in machineState.isLeaf[n] }
            let inners = nodes.subtracting(leaves)
            let nodeValues = nodes.mapping { n in Node.first(n) }.inserting(noNode)
            Invariant("TypeOk") {
                nodes.contains(machineState.root) && nodeValues.contains(machineState.focus) && machineState.isLeaf.keys == nodes && machineState.keysOf.keys == nodes
                machineState.childOf.keys == indices && machineState.lastOf.keys == nodes && machineState.valOf.keys == indices
                nodes.allSatisfy { n in machineState.keysOf[n].isSubset(of:keys) && nodeValues.contains(machineState.lastOf[n]) }
                indices.allSatisfy { i in nodeValues.contains(machineState.childOf[i]) && values.inserting(Atom.absent).contains(machineState.valOf[i]) }
                IntRange(1,through:machineState.toSplit.count).allSatisfy { i in nodes.contains(machineState.toSplit[i]) }
                machineState.op == noReply || machineState.op == Reply.first("get") || machineState.op == Reply.first("insert") || machineState.op == Reply.first("update")
                machineState.ret == noReply || machineState.ret == Reply.second(Atom.missing) || machineState.ret == Reply.first("ok") || machineState.ret == Reply.first("error") || values.contains { v in machineState.ret == Reply.second(v) }
                FormalSet<Atom>([.ready,.get,.find,.which,.add,.splitLeaf,.splitInner,.rootLeaf,.rootInner,.update]).contains(machineState.state)
            }
            Invariant("InnersMustHaveLast") { inners.allSatisfy { n in machineState.lastOf[n] != noNode } }
            Invariant("LeavesCantHaveLast") { leaves.allSatisfy { n in machineState.lastOf[n] == noNode } }
            Invariant("KeyOrderPreserved") { inners.allSatisfy { n in machineState.keysOf[n].allSatisfy { k in
                machineState.keysOf[machineState.childOf[Pair.literal(n,k)].assuming(Int.self)].allSatisfy { j in j < k }
            } } }
            Invariant("KeysInLeavesAreUnique") {
                leaves.allSatisfy { a in leaves.allSatisfy { b in a == b || machineState.keysOf[a].intersection(machineState.keysOf[b]).isEmpty } }
            }
            Invariant("FreeNodesRemain") { !free.isEmpty }
        }
    }
}

package enum BoundedBTreeChecks {
    package typealias Run = BoundedBTree.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(maxKey: 4, maxNode: 8, capacity: 2, values: [.x, .y, .z]),
                     checking: [.TypeOk, .InnersMustHaveLast, .LeavesCantHaveLast, .KeyOrderPreserved, .KeysInLeavesAreUnique, .FreeNodesRemain])
        }
    }
}
