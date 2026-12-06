// Reads and writes of a register are placed in a serial order between issue and completion.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/AdvancedExamples/InnerSerial.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum InnerSerialModel {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain {
        case p1, p2, r1, a1, v1, v2, done = "Done", initWr = "InitWr"
        package static var defaultValue: Self { .p1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct RegisterValue: Hashable, Sendable {
        package let adr: Atom
        package let val: Atom
        package let op: String
    }
    package struct Operation: Hashable, Sendable {
        package let req: RegisterValue
        package let reg: Atom
    }
    package struct OperationID: Hashable, Sendable {
        package let proc: Atom
        package let idx: Int
    }
    package typealias Origin = OneOf<OperationID, Atom>
    package struct ResponseSubject: Hashable, Sendable {
        package let proc: Atom
        package let reg: Atom
        package let idx: Int
    }
    package struct ReadOperation: Hashable, Sendable {
        package let req: RegisterValue
        package let reg: Atom
        package let source: Origin
    }
    package typealias QueueEntry = OneOf<Operation, ReadOperation>
    private enum Step: String, CaseIterable {
        case issueRequest = "IssueRequest"
        case completeWrite = "RespondToWr"
        case completeRead = "RespondToRd"
        case extendOperationOrder = "Internal"
    }
    package static var spec: TLASpec {
        #spec("MCInnerSerial") { (scope: SpecificationScope) in
            Extends(.naturals, .sequences, .finiteSets)
            let processes = scope.parameter(tlaName: "Proc", as: Set<Atom>.self, in: Subsets(of: Set<Atom>([Atom.p1, Atom.p2])))
            let registers = scope.parameter(tlaName: "Reg", as: Set<Atom>.self, in: Subsets(of: Set<Atom>([Atom.r1])))
            let addresses = scope.parameter(tlaName: "Adr", as: Set<Atom>.self, in: Subsets(of: Set<Atom>([Atom.a1])))
            let values = scope.parameter(tlaName: "Val", as: Set<Atom>.self, in: Subsets(of: Set<Atom>([Atom.v1, Atom.v2])))
            let initialWrite = scope.parameter(tlaName: "InitWr_1", as: Atom.self, in: Set<Atom>([Atom.initWr]))
            let maxQueueLength = scope.parameter(tlaName: "MaxQLen", as: Int.self, in: 1...1)
            let free: Expr<Set<RegisterValue>> = addresses.flatMapping { a in values.mapping { v in RegisterValue.expression(adr: a, val: v, op: "Free") } }
            let requests: Expr<Set<RegisterValue>> = addresses.flatMapping { a in values.flatMapping { v in
                Set<String>(["Rd", "Wr"]).mapping { op in RegisterValue.expression(adr: a, val: v, op: op) }
            } }
            let registerFile = scope.sharedVar(tlaName: "regFile", initiallyIn: Functions(from: processes, to: Functions(from: registers, to: free)))
            let operationQueues = scope.sharedVar(tlaName: "opQ", initial: Dictionary<Atom, [QueueEntry]>.mapping(over: processes) { _ in [QueueEntry]() })
            let operationOrder = scope.sharedVar(tlaName: "opOrder", initial: Set<TupleExpr<OperationID>>())
            let extendOperationOrder: StatementMacro<Void> = Macro {
                let ids: Expr<Set<OperationID>> = processes.flatMapping { p in
                    IntRange(1, through: operationQueues[p].count).mapping { i in OperationID.expression(proc: p, idx: i) }
                }
                let edges: Expr<Set<TupleExpr<OperationID>>> = ids.flatMapping { i in ids.mapping { j in TupleExpr<OperationID>.literal(i, j) } }
                let requestsAfter: Expr<Dictionary<OperationID, RegisterValue>> = Dictionary<OperationID, RegisterValue>.mapping(over: ids) { i in
                    let queue: Expr<[QueueEntry]> = operationQueues[i.proc].expr
                    let entry: Expr<QueueEntry> = queue[i.idx]
                    let isRead: Expr<Bool> = entry.recordFields.contains("source")
                    return If(isRead, then: entry.assuming(ReadOperation.self).req,
                        else: entry.assuming(Operation.self).req)
                }
                With(Subsets(of: edges)) { total in
                    Guard(ids.allSatisfy { i in !total.contains(TupleExpr<OperationID>.literal(i, i)) })
                    Guard(ids.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        ids.allSatisfy { (j: WithValue<OperationID>) -> Expr<Bool> in
                            let same: Expr<Bool> = i == j
                            let forward: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(i, j))
                            let reverse: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(j, i))
                            return same || forward || reverse
                        }
                    })
                    Guard(ids.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        ids.allSatisfy { (j: WithValue<OperationID>) -> Expr<Bool> in
                            ids.allSatisfy { (k: WithValue<OperationID>) -> Expr<Bool> in
                                let first: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(i, j))
                                let second: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(j, k))
                                let direct: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(i, k))
                                return !first || !second || direct
                            }
                        }
                    })
                    Guard(ids.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        ids.allSatisfy { (j: WithValue<OperationID>) -> Expr<Bool> in
                            let differentProcess: Expr<Bool> = i.proc != j.proc
                            let reversedIndex: Expr<Bool> = i.idx >= j.idx
                            let ordered: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(i, j))
                            return differentProcess || reversedIndex || ordered
                        }
                    })
                    let reads: Expr<Set<OperationID>> = ids.filter { i in
                        operationQueues[i.proc][i.idx].recordFields.contains("source")
                    }
                    Guard(reads.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        !ids.contains { (j: WithValue<OperationID>) -> Expr<Bool> in
                            let isWrite: Expr<Bool> = requestsAfter[j].op == "Wr"
                            let sameAddress: Expr<Bool> = requestsAfter[j].adr == requestsAfter[i].adr
                            let orderedBeforeRead: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(j, i))
                            let entry: Expr<QueueEntry> = operationQueues[i.proc][i.idx].expr
                            let source: Expr<Origin> = entry.assuming(ReadOperation.self).source
                            let isInitial: Expr<Bool> = source == Origin.second(initialWrite)
                            let afterSource: Expr<Bool> = ids.contains { sourceID in
                                let origin = source.assuming(OperationID.self)
                                let sameProcess: Expr<Bool> = sourceID.proc == origin.proc
                                let sameIndex: Expr<Bool> = sourceID.idx == origin.idx
                                let sourcePrecedesWrite: Expr<Bool> = total.contains(TupleExpr<OperationID>.literal(sourceID, j))
                                return sameProcess && sameIndex && sourcePrecedesWrite
                            }
                            return isWrite && sameAddress && orderedBeforeRead && (isInitial || afterSource)
                        }
                    })
                    Guard(operationOrder.isSubset(of: total))
                    With(Subsets(of: total)) { candidate in
                        Guard(operationOrder.isSubset(of: candidate))
                        operationOrder.set(candidate)
                    }
                }
            }
            let operationIDs: Expr<Set<OperationID>> = processes.flatMapping { p in
                IntRange(1, through: operationQueues[p].count).mapping { idx in OperationID.expression(proc: p, idx: idx) }
            }
            let requestAt: Expr<Dictionary<OperationID, RegisterValue>> = Dictionary<OperationID, RegisterValue>.mapping(over: operationIDs) { i in
                let queue: Expr<[QueueEntry]> = operationQueues[i.proc].expr
                let entry: Expr<QueueEntry> = queue[i.idx]
                let isRead: Expr<Bool> = entry.recordFields.contains("source")
                return If(isRead, then: entry.assuming(ReadOperation.self).req,
                    else: entry.assuming(Operation.self).req)
            }
            let registerAt: Expr<Dictionary<OperationID, Atom>> = Dictionary<OperationID, Atom>.mapping(over: operationIDs) { i in
                let queue: Expr<[QueueEntry]> = operationQueues[i.proc].expr
                let entry: Expr<QueueEntry> = queue[i.idx]
                let isRead: Expr<Bool> = entry.recordFields.contains("source")
                return If(isRead, then: entry.assuming(ReadOperation.self).reg,
                    else: entry.assuming(Operation.self).reg)
            }
            let initialValue = Select(from: values) { _ in true }
            Do(Step.issueRequest, over: processes, requests, registers) { proc, req, reg in
                Guard(registerFile[proc][reg].op == "Free")
                let queued = operationQueues[proc].appending(QueueEntry.first(Operation.expression(req: req, reg: reg)))
                registerFile[proc][reg].set(req)
                operationQueues[proc].set(queued)
                extendOperationOrder()
            }
            let completeWrite: AtomicStep = Do(Step.completeWrite, over: processes, registers) { proc, reg in
                Guard(registerFile[proc][reg].op == "Wr")
                let idx: Expr<Int> = Select(from: IntRange(1, through: operationQueues[proc].count)) { i in
                    registerAt[OperationID.expression(proc: proc, idx: i)] == reg
                }
                let id: Expr<OperationID> = OperationID.expression(proc: proc, idx: idx)
                let done: Expr<QueueEntry> = QueueEntry.first(Operation.expression(
                    req: RegisterValue.expression(adr: requestAt[id].adr, val: requestAt[id].val, op: requestAt[id].op),
                    reg: Atom.done))
                let queue: Expr<[QueueEntry]> = SequenceMapping(length: operationQueues[proc].count) { i in
                    If(i == idx, then: done, else: operationQueues[proc][i])
                }
                registerFile[proc][reg].op.set("Free")
                operationQueues[proc].set(queue)
                extendOperationOrder()
            }
            let completeRead: AtomicStep = Do(Step.completeRead, over: processes, registers) { proc, reg in
                let req: Expr<RegisterValue> = registerFile[proc][reg].expr
                Guard(req.op == "Rd")
                let idx: Expr<Int> = Select(from: IntRange(1, through: operationQueues[proc].count)) { i in
                    registerAt[OperationID.expression(proc: proc, idx: i)] == reg
                }
                let writes: Expr<Set<OperationID>> = operationIDs.filter { w in
                    requestAt[w].op == "Wr" && requestAt[w].adr == req.adr
                }
                let sources: Expr<Set<Origin>> = writes.mapping { w in Origin.first(w) }.inserting(Origin.second(initialWrite))
                With(sources) { src in
                    let val: Expr<Atom> = If(src == Origin.second(initialWrite), then: initialValue,
                        else: requestAt[Select(from: writes) { w in
                            w.proc == src.assuming(OperationID.self).proc && w.idx == src.assuming(OperationID.self).idx
                        }].val)
                    let reply: Expr<RegisterValue> = RegisterValue.expression(adr: req.adr, val: val, op: "Rd")
                    let done: Expr<QueueEntry> = QueueEntry.second(ReadOperation.expression(req: reply, reg: Atom.done, source: src))
                    let queue: Expr<[QueueEntry]> = SequenceMapping(length: operationQueues[proc].count) { i in
                        If(i == idx, then: done, else: operationQueues[proc][i])
                    }
                    registerFile[proc][reg].val.set(val)
                    registerFile[proc][reg].op.set("Free")
                    operationQueues[proc].set(queue)
                    extendOperationOrder()
                }
            }
            let extendOrder = Do(Step.extendOperationOrder) { extendOperationOrder() }
            // With two processes and one queue entry each, a nonstuttering Internal step
            // orders their two live IDs. Every other distinct-ID pair is disabled.
            WeakFairness(extendOrder)
            WeakFairness(eachOf: [completeRead, completeWrite])
            let registerValues = free.union(requests)
            let completedReads = operationIDs.filter { i in operationQueues[i.proc][i.idx].recordFields.contains("source") }
            let domainsMatch: Expr<Bool> = registerFile.keys == processes && operationQueues.keys == processes
            let registersMatch: Expr<Bool> = processes.allSatisfy { (p: WithValue<Atom>) -> Expr<Bool> in
                let keysMatch: Expr<Bool> = registerFile[p].keys == registers
                let valuesMatch: Expr<Bool> = registers.allSatisfy { (r: WithValue<Atom>) -> Expr<Bool> in
                    let validValue: Expr<Bool> = registerValues.contains(registerFile[p][r])
                    let activeCount: Expr<Int> = operationIDs.filter { i in
                        i.proc == p && registerAt[i] == r
                    }.count
                    let isFree: Expr<Bool> = registerFile[p][r].op == "Free"
                    let expectedCount: Expr<Int> = If(isFree, then: 0, else: 1)
                    let countMatches: Expr<Bool> = activeCount == expectedCount
                    return validValue && countMatches
                }
                return keysMatch && valuesMatch
            }
            let edgesArePairs: Expr<Bool> = operationOrder.allSatisfy { edge in
                edge.count == 2 && operationIDs.contains(edge[1]) && operationIDs.contains(edge[2])
            }
            let requestsMatch: Expr<Bool> = operationIDs.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                let request: Expr<RegisterValue> = requestAt[i]
                let register: Expr<Atom> = registerAt[i]
                let validAddress: Expr<Bool> = addresses.contains(request.adr)
                let validValue: Expr<Bool> = values.contains(request.val)
                let validOperation: Expr<Bool> = Set<String>(["Rd", "Wr"]).contains(request.op)
                let isDone: Expr<Bool> = register == Atom.done
                let isCompletedRead: Expr<Bool> = completedReads.contains(i)
                let isRead: Expr<Bool> = request.op == "Rd"
                let isWrite: Expr<Bool> = request.op == "Wr"
                let finishedMatches: Expr<Bool> = If(isCompletedRead, then: isRead, else: isWrite)
                let validRegister: Expr<Bool> = registers.contains(register)
                let current: Expr<RegisterValue> = registerFile[i.proc][register].expr
                let sameAddress: Expr<Bool> = current.adr == request.adr
                let sameOperation: Expr<Bool> = current.op == request.op
                let sameValue: Expr<Bool> = current.val == request.val
                let pendingMatches: Expr<Bool> = validRegister && !isCompletedRead && sameAddress && sameOperation && sameValue
                let statusMatches: Expr<Bool> = If(isDone, then: finishedMatches, else: pendingMatches)
                return validAddress && validValue && validOperation && statusMatches
            }
            let readsMatch: Expr<Bool> = completedReads.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                let read: Expr<ReadOperation> = operationQueues[i.proc][i.idx].assuming(ReadOperation.self)
                let fromInitial: Expr<Bool> = read.source == Origin.second(initialWrite)
                let matchesInitial: Expr<Bool> = requestAt[i].val == initialValue
                let matchesWriter: Expr<Bool> = operationIDs.contains { (w: WithValue<OperationID>) -> Expr<Bool> in
                    let writer: Expr<OperationID> = read.source.assuming(OperationID.self)
                    let sameProcess: Expr<Bool> = w.proc == writer.proc
                    let sameIndex: Expr<Bool> = w.idx == writer.idx
                    let isWrite: Expr<Bool> = requestAt[w].op == "Wr"
                    let sameAddress: Expr<Bool> = requestAt[w].adr == requestAt[i].adr
                    let sameValue: Expr<Bool> = requestAt[w].val == requestAt[i].val
                    return sameProcess && sameIndex && isWrite && sameAddress && sameValue
                }
                return If(fromInitial, then: matchesInitial, else: matchesWriter)
            }
            Invariant("DataInvariant") {
                domainsMatch && registersMatch && edgesArePairs && requestsMatch && readsMatch
            }
            Constraint(processes.allSatisfy { p in operationQueues[p].count <= maxQueueLength })
            // Index -1 identifies a register obligation. MCNat starts at zero.
            let slots = processes.flatMapping { p in registers.mapping { r in ResponseSubject.expression(proc: p, reg: r, idx: -1) } }
            let subjects = slots.union(processes.flatMapping { p in
                IntRange(0, through: maxQueueLength).mapping { i in ResponseSubject.expression(proc: p, reg: p, idx: i) }
            })
            let completedIDs = operationIDs.filter { i in registerAt[i] == Atom.done }
            Temporal("AlwaysResponds", forEach: subjects) { s in
                .conditional(s.idx == -1,
                    then: .leadsTo(registerFile[s.proc][s.reg].op != "Free", registerFile[s.proc][s.reg].op == "Free"),
                    else: .leadsTo(operationIDs.contains(OperationID.expression(proc: s.proc, idx: s.idx)),
                        completedIDs.contains(OperationID.expression(proc: s.proc, idx: s.idx))))
            }
        }
    }
}

package enum InnerSerialChecks {
    package typealias Run = InnerSerialModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(processes: [.p1, .p2], registers: [.r1], addresses: [.a1], values: [.v1, .v2], initialWrite: .initWr, maxQueueLength: 1),
                     checking: [.DataInvariant, .AlwaysResponds])
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream] } }
}
