// Reads and writes of a register are placed in a serial order between issue and completion.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/AdvancedExamples/InnerSerial.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCInnerSerial") @TLAModel
package struct InnerSerialModel {
    package enum Atom: CaseIterable {
        case p1, p2, r1, a1, v1, v2
        @TLAName("Done") case done
        @TLAName("InitWr") case initWr
    }
    package struct RegisterValue: Hashable, Sendable {
        package let adr: Atom
        package let val: Atom
        package let op: String
    }
    package struct OperationID: Hashable, Sendable {
        package let proc: Atom
        package let idx: Int
    }
    /// Where a completed read took its value: a write operation, or the initial write.
    package enum Origin: Hashable, Sendable {
        case write(OperationID)
        case initial
    }
    package struct ResponseSubject: Hashable, Sendable {
        package let proc: Atom
        package let reg: Atom
        package let idx: Int
    }
    /// An operation in a process's queue. A completed read also records the source of its value.
    package enum QueueEntry: Hashable, Sendable {
        case operation(req: RegisterValue, reg: Atom)
        case completedRead(req: RegisterValue, reg: Atom, source: Origin)
    }
    @TLAName("Proc") package let processes: Set<Atom>
    @TLAName("Reg") package let registers: Set<Atom>
    @TLAName("Adr") package let addresses: Set<Atom>
    @TLAName("Val") package let values: Set<Atom>
    @TLAName("InitWr_1") package let initialWrite: Atom
    @TLAName("MaxQLen") package let maxQueueLength: Int

    @TLAName("regFile") private(set) package var registerFile: TotalMap<Atom, TotalMap<Atom, RegisterValue>>
    @TLAName("opQ") private(set) package var operationQueues: TotalMap<Atom, [QueueEntry]>
    @TLAName("opOrder") private(set) package var operationOrder: Set<[OperationID]> = Set<[OperationID]>()

    init(processes: Set<Atom>, registers: Set<Atom>, addresses: Set<Atom>, values: Set<Atom>, initialWrite: Atom, maxQueueLength: Int) {
        self.processes = processes
        self.registers = registers
        self.addresses = addresses
        self.values = values
        self.initialWrite = initialWrite
        self.maxQueueLength = maxQueueLength
        registerFile = #anyOf(TotalMap.all(from: processes, to: TotalMap.all(from: registers,
            to: Self.registerValues(addresses, values: values, operations: Set(["Free"])))))
        operationQueues = TotalMap(keys: processes, repeating: [QueueEntry]())
    }

    private static func registerValues(_ addresses: Set<Atom>, values: Set<Atom>, operations: Set<String>) -> Set<RegisterValue> {
        Set(addresses.flatMap { address in
            Set(values.flatMap { value in
                operations.map { operation in RegisterValue(adr: address, val: value, op: operation) }
            })
        })
    }

    var requests: Set<RegisterValue> { Self.registerValues(addresses, values: values, operations: Set(["Rd", "Wr"])) }
    var registerValues: Set<RegisterValue> { Self.registerValues(addresses, values: values, operations: Set(["Free", "Rd", "Wr"])) }

    // Operation IDs retain the one-based indices used by the upstream specification.
    var operationIDs: Set<OperationID> {
        Set(processes.flatMap { process in
            (0..<operationQueues[process].count).map { offset in OperationID(proc: process, idx: offset + 1) }
        })
    }

    var requestAt: TotalMap<OperationID, RegisterValue> {
        TotalMap(keys: operationIDs) { id in Self.request(of: operationQueues[id.proc][id.idx - 1]) }
    }

    var registerAt: TotalMap<OperationID, Atom> {
        TotalMap(keys: operationIDs) { id in Self.register(of: operationQueues[id.proc][id.idx - 1]) }
    }

    private static func request(of entry: QueueEntry) -> RegisterValue {
        switch entry {
        case .operation(let req, _): req
        case .completedRead(let req, _, _): req
        }
    }

    private static func register(of entry: QueueEntry) -> Atom {
        switch entry {
        case .operation(_, let reg): reg
        case .completedRead(_, let reg, _): reg
        }
    }

    private static func isCompletedRead(_ entry: QueueEntry) -> Bool {
        if case .completedRead(_, _, _) = entry { true } else { false }
    }

    var initialValue: Atom { #choose(from: values) { _ in true } }
    var completedReads: Set<OperationID> {
        operationIDs.filter { id in Self.isCompletedRead(operationQueues[id.proc][id.idx - 1]) }
    }

    private mutating func selectOrderExtension() throws {
        let ids = operationIDs
        // A total order is one arrangement of the operations: each one comes before all that follow it.
        let arrangement = try #oneOf(Self.arrangements(ids))
        let requests = requestAt
        let positions = Set(0..<arrangement.count)
        let total = Set(positions.flatMap { earlier in
            positions.filter { later in earlier < later }.map { later in [arrangement[earlier], arrangement[later]] }
        })
        try #when(ids.allSatisfy { first in ids.allSatisfy { second in
            first.proc != second.proc || first.idx >= second.idx || total.contains([first, second])
        } })
        try #when(completedReads.allSatisfy { read in
            switch operationQueues[read.proc][read.idx - 1] {
            case .completedRead(_, _, let source):
                !ids.contains { write in
                    let afterSource = source == Origin.initial || ids.contains { origin in
                        source == Origin.write(origin) && total.contains([origin, write])
                    }
                    return requests[write].op == "Wr" && requests[write].adr == requests[read].adr
                        && total.contains([write, read]) && afterSource
                }
            default: true
            }
        })
        try #when(operationOrder.isSubset(of: total))
        let added = try #oneOf(Set.all(subsetsOf: total.subtracting(operationOrder)))
        operationOrder.formUnion(added)
    }

    /// Every way to put `members` in a row.
    private static func arrangements<Element: Hashable>(_ members: Set<Element>) -> Set<[Element]> {
        func rows(_ remaining: Set<Element>) -> Set<[Element]> {
            guard !remaining.isEmpty else { return Set([[]]) }
            return Set(remaining.flatMap { last in
                rows(remaining.subtracting([last])).map { row in row + [last] }
            })
        }
        return rows(members)
    }

    @TLAName("IssueRequest") @Action
    mutating func issueRequest(@In(\Self.processes) proc: Atom, @In(\Self.requests) req: RegisterValue, @In(\Self.registers) reg: Atom) throws {
        try #when(registerFile[proc][reg].op == "Free")
        registerFile[proc][reg] = req
        operationQueues[proc].append(QueueEntry.operation(req: req, reg: reg))
        try selectOrderExtension()
    }

    @TLAName("RespondToWr") @Action
    mutating func completeWrite(@In(\Self.processes) proc: Atom, @In(\Self.registers) reg: Atom) throws {
        let current = registerFile[proc][reg]
        try #when(current.op == "Wr")
        let offset = #choose(from: Set(0..<operationQueues[proc].count)) { offset in
            registerAt[OperationID(proc: proc, idx: offset + 1)] == reg
        }
        let id = OperationID(proc: proc, idx: offset + 1)
        let done = QueueEntry.operation(req: requestAt[id], reg: Atom.done)
        registerFile[proc][reg] = RegisterValue(adr: current.adr, val: current.val, op: "Free")
        operationQueues[proc][offset] = done
        try selectOrderExtension()
    }

    @TLAName("RespondToRd") @Action
    mutating func completeRead(@In(\Self.processes) proc: Atom, @In(\Self.registers) reg: Atom) throws {
        let req = registerFile[proc][reg]
        try #when(req.op == "Rd")
        let offset = #choose(from: Set(0..<operationQueues[proc].count)) { offset in
            registerAt[OperationID(proc: proc, idx: offset + 1)] == reg
        }
        let writes = operationIDs.filter { write in requestAt[write].op == "Wr" && requestAt[write].adr == req.adr }
        let sources = Set(writes.map { write in Origin.write(write) }).union([Origin.initial])
        let source = try #oneOf(sources)
        let value = switch source {
        case .write(let write): requestAt[write].val
        case .initial: initialValue
        }
        let reply = RegisterValue(adr: req.adr, val: value, op: "Rd")
        let done = QueueEntry.completedRead(req: reply, reg: Atom.done, source: source)
        registerFile[proc][reg] = RegisterValue(adr: req.adr, val: value, op: "Free")
        operationQueues[proc][offset] = done
        try selectOrderExtension()
    }

    @Fair @TLAName("Internal") @Action
    mutating func extendOperationOrder() throws { try selectOrderExtension() }

    @Fairness func responseProgress(@In(\Self.processes) proc: Atom) -> FairnessRule<Action> {
        .weak(anyOf: [.completeRead(proc: proc), .completeWrite(proc: proc)])
    }

    @TLAName("DataInvariant") @Invariant var dataInvariant: Bool {
        let domainsMatch = Set(registerFile.keys) == processes && Set(operationQueues.keys) == processes
        let registersMatch = processes.allSatisfy { process in
            let keysMatch = Set(registerFile[process].keys) == registers
            let valuesMatch = registers.allSatisfy { register in
                let current = registerFile[process][register]
                let activeCount = operationIDs.filter { id in id.proc == process && registerAt[id] == register }.count
                return registerValues.contains(current) && activeCount == (current.op == "Free" ? 0 : 1)
            }
            return keysMatch && valuesMatch
        }
        let edgesArePairs = operationOrder.allSatisfy { edge in
            edge.count == 2 && operationIDs.contains(edge[0]) && operationIDs.contains(edge[1])
        }
        let requestsMatch = operationIDs.allSatisfy { id in
            let request = requestAt[id]
            let register = registerAt[id]
            let validRequest = addresses.contains(request.adr) && values.contains(request.val) && Set(["Rd", "Wr"]).contains(request.op)
            let isCompletedRead = completedReads.contains(id)
            return validRequest && (register == Atom.done
                ? (isCompletedRead ? request.op == "Rd" : request.op == "Wr")
                : registers.contains(register) && !isCompletedRead && registerFile[id.proc][register] == request)
        }
        let readsMatch = completedReads.allSatisfy { id in
            switch operationQueues[id.proc][id.idx - 1] {
            case .completedRead(_, _, let source):
                source == Origin.initial ? requestAt[id].val == initialValue
                    : operationIDs.contains { writer in
                        let request = requestAt[writer]
                        return source == Origin.write(writer) && request.op == "Wr"
                            && request.adr == requestAt[id].adr && request.val == requestAt[id].val
                    }
            default: true
            }
        }
        return domainsMatch && registersMatch && edgesArePairs && requestsMatch && readsMatch
    }

    @Constraint var boundedQueues: Bool { processes.allSatisfy { process in operationQueues[process].count <= maxQueueLength } }

    // Index -1 identifies a register obligation. MCNat starts at zero.
    var subjects: Set<ResponseSubject> {
        Set(processes.flatMap { process in registers.map { register in ResponseSubject(proc: process, reg: register, idx: -1) } })
            .union(Set(processes.flatMap { process in
                (0...maxQueueLength).map { index in ResponseSubject(proc: process, reg: process, idx: index) }
            }))
    }

    var completedIDs: Set<OperationID> { operationIDs.filter { id in registerAt[id] == Atom.done } }

    @TLAName("AlwaysResponds") @Temporal func alwaysResponds(@In(\Self.subjects) subject: ResponseSubject) -> TemporalProperty {
        // A register subject asks that a busy register becomes free; a queue subject that an issued operation completes.
        .leadsTo(
            subject.idx == -1 ? registerFile[subject.proc][subject.reg].op != "Free"
                : operationIDs.contains(OperationID(proc: subject.proc, idx: subject.idx)),
            subject.idx == -1 ? registerFile[subject.proc][subject.reg].op == "Free"
                : completedIDs.contains(OperationID(proc: subject.proc, idx: subject.idx)))
    }
}

package enum InnerSerialChecks {
    package typealias Run = InnerSerialModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            .run("Upstream",
                     configuration: .init(processes: [.p1, .p2], registers: [.r1], addresses: [.a1], values: [.v1, .v2], initialWrite: .initWr, maxQueueLength: 1),
                     checking: [.DataInvariant, .AlwaysResponds])
        }
    }
}
