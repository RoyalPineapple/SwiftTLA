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
    @TLAName("Proc") package let processes: Set<Atom>
    @TLAName("Reg") package let registers: Set<Atom>
    @TLAName("Adr") package let addresses: Set<Atom>
    @TLAName("Val") package let values: Set<Atom>
    @TLAName("InitWr_1") package let initialWrite: Atom
    @TLAName("MaxQLen") package let maxQueueLength: Int

    @TLAName("regFile") private(set) package var registerFile: [Atom: [Atom: RegisterValue]]
    @TLAName("opQ") private(set) package var operationQueues: [Atom: [QueueEntry]]
    @TLAName("opOrder") private(set) package var operationOrder: Set<[OperationID]> = Set<[OperationID]>()

    init(processes: Set<Atom>, registers: Set<Atom>, addresses: Set<Atom>, values: Set<Atom>, initialWrite: Atom, maxQueueLength: Int) {
        self.processes = processes
        self.registers = registers
        self.addresses = addresses
        self.values = values
        self.initialWrite = initialWrite
        self.maxQueueLength = maxQueueLength
        registerFile = #anyOf(Dictionary.all(from: processes, to: Dictionary.all(from: registers,
            to: Self.registerValues(addresses, values: values, operations: Set(["Free"])))))
        operationQueues = Dictionary(uniqueKeysWithValues: processes.map { process in (process, [QueueEntry]()) })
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
            (0..<operationQueues[process]!.count).map { offset in OperationID(proc: process, idx: offset + 1) }
        })
    }

    var requestAt: [OperationID: RegisterValue] {
        Dictionary(uniqueKeysWithValues: operationIDs.map { id in
            (id, Self.request(of: operationQueues[id.proc]![id.idx - 1]))
        })
    }

    var registerAt: [OperationID: Atom] {
        Dictionary(uniqueKeysWithValues: operationIDs.map { id in
            (id, Self.register(of: operationQueues[id.proc]![id.idx - 1]))
        })
    }

    private static func request(of entry: QueueEntry) -> RegisterValue {
        entry.secondValue != nil ? entry.secondValue!.req : entry.firstValue!.req
    }

    private static func register(of entry: QueueEntry) -> Atom {
        entry.secondValue != nil ? entry.secondValue!.reg : entry.firstValue!.reg
    }

    var initialValue: Atom { #choose(from: values) { _ in true } }
    var completedReads: Set<OperationID> {
        operationIDs.filter { id in operationQueues[id.proc]![id.idx - 1].secondValue != nil }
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
            !ids.contains { write in
                let source = operationQueues[read.proc]![read.idx - 1].secondValue!.source
                let isInitial = source == Origin.second(initialWrite)
                let afterSource = isInitial || ids.contains { origin in
                    origin == source.firstValue! && total.contains([origin, write])
                }
                return requests[write]!.op == "Wr" && requests[write]!.adr == requests[read]!.adr
                    && total.contains([write, read]) && afterSource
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
        try #when(registerFile[proc]![reg]!.op == "Free")
        registerFile[proc]![reg] = req
        operationQueues[proc]!.append(QueueEntry.first(Operation(req: req, reg: reg)))
        try selectOrderExtension()
    }

    @TLAName("RespondToWr") @Action
    mutating func completeWrite(@In(\Self.processes) proc: Atom, @In(\Self.registers) reg: Atom) throws {
        let current = registerFile[proc]![reg]!
        try #when(current.op == "Wr")
        let offset = #choose(from: Set(0..<operationQueues[proc]!.count)) { offset in
            registerAt[OperationID(proc: proc, idx: offset + 1)]! == reg
        }
        let id = OperationID(proc: proc, idx: offset + 1)
        let done = QueueEntry.first(Operation(req: requestAt[id]!, reg: Atom.done))
        registerFile[proc]![reg] = RegisterValue(adr: current.adr, val: current.val, op: "Free")
        operationQueues[proc]![offset] = done
        try selectOrderExtension()
    }

    @TLAName("RespondToRd") @Action
    mutating func completeRead(@In(\Self.processes) proc: Atom, @In(\Self.registers) reg: Atom) throws {
        let req = registerFile[proc]![reg]!
        try #when(req.op == "Rd")
        let offset = #choose(from: Set(0..<operationQueues[proc]!.count)) { offset in
            registerAt[OperationID(proc: proc, idx: offset + 1)]! == reg
        }
        let writes = operationIDs.filter { write in requestAt[write]!.op == "Wr" && requestAt[write]!.adr == req.adr }
        let sources = Set(writes.map { write in Origin.first(write) }).union([Origin.second(initialWrite)])
        let source = try #oneOf(sources)
        let value = source == Origin.second(initialWrite) ? initialValue : requestAt[#choose(from: writes) { write in
            write == source.firstValue!
        }]!.val
        let reply = RegisterValue(adr: req.adr, val: value, op: "Rd")
        let done = QueueEntry.second(ReadOperation(req: reply, reg: Atom.done, source: source))
        registerFile[proc]![reg] = RegisterValue(adr: req.adr, val: value, op: "Free")
        operationQueues[proc]![offset] = done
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
            let keysMatch = Set(registerFile[process]!.keys) == registers
            let valuesMatch = registers.allSatisfy { register in
                let current = registerFile[process]![register]!
                let activeCount = operationIDs.filter { id in id.proc == process && registerAt[id]! == register }.count
                return registerValues.contains(current) && activeCount == (current.op == "Free" ? 0 : 1)
            }
            return keysMatch && valuesMatch
        }
        let edgesArePairs = operationOrder.allSatisfy { edge in
            edge.count == 2 && operationIDs.contains(edge[0]) && operationIDs.contains(edge[1])
        }
        let requestsMatch = operationIDs.allSatisfy { id in
            let request = requestAt[id]!
            let register = registerAt[id]!
            let validRequest = addresses.contains(request.adr) && values.contains(request.val) && Set(["Rd", "Wr"]).contains(request.op)
            let isCompletedRead = completedReads.contains(id)
            return validRequest && (register == Atom.done
                ? (isCompletedRead ? request.op == "Rd" : request.op == "Wr")
                : registers.contains(register) && !isCompletedRead && registerFile[id.proc]![register]! == request)
        }
        let readsMatch = completedReads.allSatisfy { id in
            let read = operationQueues[id.proc]![id.idx - 1].secondValue!
            let matchesInitial = requestAt[id]!.val == initialValue
            let matchesWriter = operationIDs.contains { writer in
                let request = requestAt[writer]!
                return read.source == Origin.first(writer) && request.op == "Wr"
                    && request.adr == requestAt[id]!.adr && request.val == requestAt[id]!.val
            }
            return read.source == Origin.second(initialWrite) ? matchesInitial : matchesWriter
        }
        return domainsMatch && registersMatch && edgesArePairs && requestsMatch && readsMatch
    }

    @Constraint var boundedQueues: Bool { processes.allSatisfy { process in operationQueues[process]!.count <= maxQueueLength } }

    // Index -1 identifies a register obligation. MCNat starts at zero.
    var subjects: Set<ResponseSubject> {
        Set(processes.flatMap { process in registers.map { register in ResponseSubject(proc: process, reg: register, idx: -1) } })
            .union(Set(processes.flatMap { process in
                (0...maxQueueLength).map { index in ResponseSubject(proc: process, reg: process, idx: index) }
            }))
    }

    var completedIDs: Set<OperationID> { operationIDs.filter { id in registerAt[id]! == Atom.done } }

    @TLAName("AlwaysResponds") @Temporal func alwaysResponds(@In(\Self.subjects) subject: ResponseSubject) -> TemporalProperty {
        // A register subject asks that a busy register becomes free; a queue subject that an issued operation completes.
        .leadsTo(
            subject.idx == -1 ? registerFile[subject.proc]![subject.reg]!.op != "Free"
                : operationIDs.contains(OperationID(proc: subject.proc, idx: subject.idx)),
            subject.idx == -1 ? registerFile[subject.proc]![subject.reg]!.op == "Free"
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
