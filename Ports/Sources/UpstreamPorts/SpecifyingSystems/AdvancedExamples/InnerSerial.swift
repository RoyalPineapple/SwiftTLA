// Reads and writes of a register are placed in a serial order between issue and completion.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpecifyingSystems/AdvancedExamples/InnerSerial.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum InnerSerialModel {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case p1, p2, r1, a1, v1, v2, done = "Done", initWr = "InitWr"
        package static var defaultValue: Self { .p1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct RegisterValue: Hashable, Sendable, FormalCollectionElement {
        package let adr: Atom
        package let val: Atom
        package let op: FormalString
    }
    package struct Operation: Hashable, Sendable, FormalCollectionElement {
        package let req: RegisterValue
        package let reg: Atom
    }
    package struct OperationID: Hashable, Sendable, FormalCollectionElement {
        package let proc: Atom
        package let idx: Int
    }
    package typealias Origin = OneOf<OperationID, Atom>
    package struct ResponseSubject: Hashable, Sendable, FormalCollectionElement {
        package let proc: Atom
        package let reg: Atom
        package let idx: Int
    }
    package struct ReadOperation: Hashable, Sendable, FormalCollectionElement {
        package let req: RegisterValue
        package let reg: Atom
        package let source: Origin
    }
    package typealias QueueEntry = OneOf<Operation, ReadOperation>
    package struct Configuration {
        @TLAName("Proc") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.p1, Atom.p2]))) package let processes: FormalSet<Atom>
        @TLAName("Reg") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.r1]))) package let registers: FormalSet<Atom>
        @TLAName("Adr") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.a1]))) package let addresses: FormalSet<Atom>
        @TLAName("Val") @TLADomain(Subsets(of: FormalSet<Atom>([Atom.v1, Atom.v2]))) package let values: FormalSet<Atom>
        @TLAName("InitWr_1") @TLADomain(FormalSet<Atom>([Atom.initWr])) package let initialWrite: Atom
        @TLAName("MaxQLen") @TLADomain(IntRange(1, through: 1)) package let maxQueueLength: Int
    }

    package struct State {
        @TLAName("regFile") package var registerFile: [Atom: [Atom: RegisterValue]]
        @TLAName("opQ") package var operationQueues: FormalDictionary<Atom, [QueueEntry]>
        @TLAName("opOrder") package var operationOrder: FormalSet<[OperationID]> = FormalSet<[OperationID]>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("IssueRequest") case issueRequest(proc: Atom, req: RegisterValue, reg: Atom)
        @TLAName("RespondToWr") case completeWrite(proc: Atom, reg: Atom)
        @TLAName("RespondToRd") case completeRead(proc: Atom, reg: Atom)
        @TLAName("Internal") case extendOperationOrder
    }
    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCInnerSerial") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .sequences, .finiteSets)
            let processes = config.processes
            let registers = config.registers
            let addresses = config.addresses
            let values = config.values
            let initialWrite = config.initialWrite
            let maxQueueLength = config.maxQueueLength
            let freeTag: FormalString = "Free"
            let free: Expr<Set<RegisterValue>> = addresses.flatMapping { a in
                values.mapping { v in RegisterValue.expression(adr: a, val: v, op: freeTag) }
            }
            let requests: Expr<Set<RegisterValue>> = addresses.flatMapping { a in values.flatMapping { v in
                Set<FormalString>(["Rd", "Wr"]).mapping { op in RegisterValue.expression(adr: a, val: v, op: op) }
            } }
            let state = State.initially(in: scope,
                registerFile: .oneOf(Functions(from: processes, to: Functions(from: registers, to: free))),
                operationQueues: .value(FormalDictionary<Atom, [QueueEntry]>.mapping(over: processes) { _ in [QueueEntry]() }))

            let extendOperationOrder: StatementMacro<Void> = Macro {
                let ids: Expr<Set<OperationID>> = processes.flatMapping { p in
                    IntRange(1, through: state.operationQueues[p].count).mapping { i in OperationID.expression(proc: p, idx: i) }
                }
                let edges: Expr<Set<[OperationID]>> = ids.flatMapping { i in ids.mapping { j in [OperationID]().appending(i).appending(j) } }
                let requestsAfter: Expr<FormalDictionary<OperationID, RegisterValue>> = FormalDictionary<OperationID, RegisterValue>.mapping(over: ids) { i in
                    let queue: Expr<[QueueEntry]> = state.operationQueues[i.proc].expr
                    let entry: Expr<QueueEntry> = queue[i.idx]
                    let isRead: Expr<Bool> = entry.recordFields.contains("source")
                    return If(isRead, then: entry.assuming(ReadOperation.self).req,
                        else: entry.assuming(Operation.self).req)
                }
                With(Subsets(of: edges)) { total in
                    Guard(ids.allSatisfy { i in !total.contains([OperationID]().appending(i).appending(i)) })
                    Guard(ids.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        ids.allSatisfy { (j: WithValue<OperationID>) -> Expr<Bool> in
                            let same: Expr<Bool> = i == j
                            let forward: Expr<Bool> = total.contains([OperationID]().appending(i).appending(j))
                            let reverse: Expr<Bool> = total.contains([OperationID]().appending(j).appending(i))
                            return same || forward || reverse
                        }
                    })
                    Guard(ids.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        ids.allSatisfy { (j: WithValue<OperationID>) -> Expr<Bool> in
                            ids.allSatisfy { (k: WithValue<OperationID>) -> Expr<Bool> in
                                let first: Expr<Bool> = total.contains([OperationID]().appending(i).appending(j))
                                let second: Expr<Bool> = total.contains([OperationID]().appending(j).appending(k))
                                let direct: Expr<Bool> = total.contains([OperationID]().appending(i).appending(k))
                                return !first || !second || direct
                            }
                        }
                    })
                    Guard(ids.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        ids.allSatisfy { (j: WithValue<OperationID>) -> Expr<Bool> in
                            let differentProcess: Expr<Bool> = i.proc != j.proc
                            let reversedIndex: Expr<Bool> = i.idx >= j.idx
                            let ordered: Expr<Bool> = total.contains([OperationID]().appending(i).appending(j))
                            return differentProcess || reversedIndex || ordered
                        }
                    })
                    let reads: Expr<Set<OperationID>> = ids.filter { i in
                        state.operationQueues[i.proc][i.idx].recordFields.contains("source")
                    }
                    Guard(reads.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                        !ids.contains { (j: WithValue<OperationID>) -> Expr<Bool> in
                            let isWrite: Expr<Bool> = requestsAfter[j].op == "Wr"
                            let sameAddress: Expr<Bool> = requestsAfter[j].adr == requestsAfter[i].adr
                            let orderedBeforeRead: Expr<Bool> = total.contains([OperationID]().appending(j).appending(i))
                            let entry: Expr<QueueEntry> = state.operationQueues[i.proc][i.idx].expr
                            let source: Expr<Origin> = entry.assuming(ReadOperation.self).source
                            let isInitial: Expr<Bool> = source == Origin.second(initialWrite)
                            let afterSource: Expr<Bool> = ids.contains { sourceID in
                                let origin = source.assuming(OperationID.self)
                                let sameProcess: Expr<Bool> = sourceID.proc == origin.proc
                                let sameIndex: Expr<Bool> = sourceID.idx == origin.idx
                                let sourcePrecedesWrite: Expr<Bool> = total.contains([OperationID]().appending(sourceID).appending(j))
                                return sameProcess && sameIndex && sourcePrecedesWrite
                            }
                            return isWrite && sameAddress && orderedBeforeRead && (isInitial || afterSource)
                        }
                    })
                    Guard(state.operationOrder.isSubset(of: total))
                    With(Subsets(of: total)) { candidate in
                        Guard(state.operationOrder.isSubset(of: candidate))
                        state.operationOrder.set(candidate.assuming(FormalSet<[OperationID]>.self))
                    }
                }
            }
            let operationIDs: Expr<Set<OperationID>> = processes.flatMapping { p in
                IntRange(1, through: state.operationQueues[p].count).mapping { idx in OperationID.expression(proc: p, idx: idx) }
            }
            let requestAt: Expr<FormalDictionary<OperationID, RegisterValue>> = FormalDictionary<OperationID, RegisterValue>.mapping(over: operationIDs) { i in
                let queue: Expr<[QueueEntry]> = state.operationQueues[i.proc].expr
                let entry: Expr<QueueEntry> = queue[i.idx]
                let isRead: Expr<Bool> = entry.recordFields.contains("source")
                return If(isRead, then: entry.assuming(ReadOperation.self).req,
                    else: entry.assuming(Operation.self).req)
            }
            let registerAt: Expr<FormalDictionary<OperationID, Atom>> = FormalDictionary<OperationID, Atom>.mapping(over: operationIDs) { i in
                let queue: Expr<[QueueEntry]> = state.operationQueues[i.proc].expr
                let entry: Expr<QueueEntry> = queue[i.idx]
                let isRead: Expr<Bool> = entry.recordFields.contains("source")
                return If(isRead, then: entry.assuming(ReadOperation.self).reg,
                    else: entry.assuming(Operation.self).reg)
            }
            let initialValue = Select(from: values) { _ in true }
            Do(Action.Label.issueRequest, over: processes, requests, registers) { proc, req, reg in
                Guard(state.registerFile[proc][reg].op == "Free")
                let queued = state.operationQueues[proc].appending(QueueEntry.first(Operation.expression(req: req, reg: reg)))
                state.registerFile[proc][reg].set(req)
                state.operationQueues[proc].set(queued)
                extendOperationOrder()
            }
            let completeWrite: AtomicStep = Do(Action.Label.completeWrite, over: processes, registers) { proc, reg in
                Guard(state.registerFile[proc][reg].op == "Wr")
                let idx: Expr<Int> = Select(from: IntRange(1, through: state.operationQueues[proc].count)) { i in
                    registerAt[OperationID.expression(proc: proc, idx: i)] == reg
                }
                let id: Expr<OperationID> = OperationID.expression(proc: proc, idx: idx)
                let done: Expr<QueueEntry> = QueueEntry.first(Operation.expression(
                    req: RegisterValue.expression(adr: requestAt[id].adr, val: requestAt[id].val, op: requestAt[id].op),
                    reg: Atom.done))
                let queue: Expr<[QueueEntry]> = SequenceMapping(length: state.operationQueues[proc].count) { i in
                    If(i == idx, then: done, else: state.operationQueues[proc][i])
                }
                state.registerFile[proc][reg].op.set("Free")
                state.operationQueues[proc].set(queue)
                extendOperationOrder()
            }
            let completeRead: AtomicStep = Do(Action.Label.completeRead, over: processes, registers) { proc, reg in
                let req: Expr<RegisterValue> = state.registerFile[proc][reg].expr
                Guard(req.op == "Rd")
                let idx: Expr<Int> = Select(from: IntRange(1, through: state.operationQueues[proc].count)) { i in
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
                    let reply: Expr<RegisterValue> = RegisterValue.expression(adr: req.adr, val: val, op: Expr<FormalString>("Rd"))
                    let done: Expr<QueueEntry> = QueueEntry.second(ReadOperation.expression(req: reply, reg: Atom.done, source: src))
                    let queue: Expr<[QueueEntry]> = SequenceMapping(length: state.operationQueues[proc].count) { i in
                        If(i == idx, then: done, else: state.operationQueues[proc][i])
                    }
                    state.registerFile[proc][reg].val.set(val)
                    state.registerFile[proc][reg].op.set("Free")
                    state.operationQueues[proc].set(queue)
                    extendOperationOrder()
                }
            }
            let extendOrder = Do(Action.Label.extendOperationOrder) { extendOperationOrder() }
            // With two processes and one queue entry each, a nonstuttering Internal step
            // orders their two live IDs. Every other distinct-ID pair is disabled.
            WeakFairness(extendOrder)
            WeakFairness(eachOf: [completeRead, completeWrite])
            let registerValues = free.union(requests)
            let completedReads = operationIDs.filter { i in state.operationQueues[i.proc][i.idx].recordFields.contains("source") }
            let domainsMatch: Expr<Bool> = state.registerFile.keys == processes && state.operationQueues.keys == processes
            let registersMatch: Expr<Bool> = processes.allSatisfy { (p: WithValue<Atom>) -> Expr<Bool> in
                let keysMatch: Expr<Bool> = state.registerFile[p].keys == registers
                let valuesMatch: Expr<Bool> = registers.allSatisfy { (r: WithValue<Atom>) -> Expr<Bool> in
                    let validValue: Expr<Bool> = registerValues.contains(state.registerFile[p][r])
                    let activeCount: Expr<Int> = operationIDs.filter { i in
                        i.proc == p && registerAt[i] == r
                    }.count
                    let isFree: Expr<Bool> = state.registerFile[p][r].op == "Free"
                    let expectedCount: Expr<Int> = If(isFree, then: 0, else: 1)
                    let countMatches: Expr<Bool> = activeCount == expectedCount
                    return validValue && countMatches
                }
                return keysMatch && valuesMatch
            }
            let edgesArePairs: Expr<Bool> = state.operationOrder.allSatisfy { edge in
                edge.count == 2 && operationIDs.contains(edge[1]) && operationIDs.contains(edge[2])
            }
            let requestsMatch: Expr<Bool> = operationIDs.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                let request: Expr<RegisterValue> = requestAt[i]
                let register: Expr<Atom> = registerAt[i]
                let validAddress: Expr<Bool> = addresses.contains(request.adr)
                let validValue: Expr<Bool> = values.contains(request.val)
                let validOperation: Expr<Bool> = Set<FormalString>(["Rd", "Wr"]).contains(request.op)
                let isDone: Expr<Bool> = register == Atom.done
                let isCompletedRead: Expr<Bool> = completedReads.contains(i)
                let isRead: Expr<Bool> = request.op == "Rd"
                let isWrite: Expr<Bool> = request.op == "Wr"
                let finishedMatches: Expr<Bool> = If(isCompletedRead, then: isRead, else: isWrite)
                let validRegister: Expr<Bool> = registers.contains(register)
                let current: Expr<RegisterValue> = state.registerFile[i.proc][register].expr
                let sameAddress: Expr<Bool> = current.adr == request.adr
                let sameOperation: Expr<Bool> = current.op == request.op
                let sameValue: Expr<Bool> = current.val == request.val
                let pendingMatches: Expr<Bool> = validRegister && !isCompletedRead && sameAddress && sameOperation && sameValue
                let statusMatches: Expr<Bool> = If(isDone, then: finishedMatches, else: pendingMatches)
                return validAddress && validValue && validOperation && statusMatches
            }
            let readsMatch: Expr<Bool> = completedReads.allSatisfy { (i: WithValue<OperationID>) -> Expr<Bool> in
                let read: Expr<ReadOperation> = state.operationQueues[i.proc][i.idx].assuming(ReadOperation.self)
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
            Constraint(processes.allSatisfy { p in state.operationQueues[p].count <= maxQueueLength })
            // Index -1 identifies a register obligation. MCNat starts at zero.
            let slots = processes.flatMapping { p in registers.mapping { r in ResponseSubject.expression(proc: p, reg: r, idx: -1) } }
            let subjects = slots.union(processes.flatMapping { p in
                IntRange(0, through: maxQueueLength).mapping { i in ResponseSubject.expression(proc: p, reg: p, idx: i) }
            })
            let completedIDs = operationIDs.filter { i in registerAt[i] == Atom.done }
            Temporal("AlwaysResponds", forEach: subjects) { s in
                .conditional(s.idx == -1,
                    then: .leadsTo(state.registerFile[s.proc][s.reg].op != "Free", state.registerFile[s.proc][s.reg].op == "Free"),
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
}
