// Transactions read and update a key-value store using snapshots.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/KeyValueStore/KVsnap.tla
// The isolation check ports the upstream `ClientCentric` and `Util` modules of the same revision as helper functions.

import SwiftTLA
import SwiftTLAMacros

/// The bounded KeyValueStore snapshot-isolation model from the upstream PlusCal corpus.
@TLAName("KVsnap") @TLAModel
package struct KVsnapModel {
    package enum Key: CaseIterable, Sendable {
        case k1, k2
    }

    package enum Transaction: CaseIterable, Sendable {
        case t1, t2, t3
    }

    package enum NoValue: CaseIterable, Sendable {
        @TLAName("NoVal") case noVal
    }

    package enum OperationKind: String, CaseIterable, Sendable {
        case read, write
    }

    package typealias Value = OneOf<Transaction, NoValue>

    /// ClientCentric's `Operation`: a read or write of a key and value.
    package struct Operation: Hashable, Sendable {
        package let op: OperationKind
        package let key: Key
        package let value: Value
    }

    /// ClientCentric's `ExecutionElem`: a transaction and the state it reads from.
    package struct ExecutionElement: Hashable, Sendable {
        package let parentState: [Key: Value]
        package let transaction: [Operation]
    }

    /// The accumulator ClientCentric's `executions` folds each ordering into.
    package struct ExecutionAccumulator: Hashable, Sendable {
        package let execution: [ExecutionElement]
        package let nextState: [Key: Value]
    }

    private static let keys = Set<Key>([.k1, .k2])
    private static let transactionIDs = Set<Transaction>([.t1, .t2, .t3])
    private static let values = Set<Value>([
        Value.first(Transaction.t1), Value.first(Transaction.t2), Value.first(Transaction.t3), Value.second(NoValue.noVal)
    ])

    private(set) package var store: [Key: Value]
    private(set) package var tx: Set<Transaction>
    private(set) package var missed: [Transaction: Set<Key>]

    private(set) var snapshotStore: [Transaction: [Key: Value]]
    @TLAName("read_keys") private(set) var readKeys: [Transaction: Set<Key>]
    @TLAName("write_keys") private(set) var writeKeys: [Transaction: Set<Key>]
    private(set) var ops: [Transaction: [Operation]]

    init() {
        store = Self.initialState(Self.keys)
        tx = Set<Transaction>()
        missed = Dictionary(uniqueKeysWithValues: Self.transactionIDs.map { ($0, Set<Key>()) })
        snapshotStore = Dictionary(uniqueKeysWithValues: Self.transactionIDs.map { ($0, Self.initialState(Self.keys)) })
        readKeys = Dictionary(uniqueKeysWithValues: Self.transactionIDs.map { ($0, Set<Key>()) })
        writeKeys = Dictionary(uniqueKeysWithValues: Self.transactionIDs.map { ($0, Set<Key>()) })
        ops = Dictionary(uniqueKeysWithValues: Self.transactionIDs.map { ($0, [Operation]()) })
    }

    private var transactions: Set<Transaction> { Self.transactionIDs }

    @TLAName("InitialState")
    private static func initialState(_ keys: Set<Key>) -> [Key: Value] {
        Dictionary(uniqueKeysWithValues: keys.map { key in (key, Value.second(NoValue.noVal)) })
    }

    private static func transactionValue(_ id: Transaction) -> Value { Value.first(id) }

    /// `CHOOSE f \in [1..Cardinality(S) -> S] : Range(f) = S` picks the least such function: the least member
    /// first, then the least ordering of the rest.
    private static func sequence(of operations: Set<Operation>) -> [Operation] {
        func ordered(_ remaining: Set<Operation>) -> [Operation] {
            guard !remaining.isEmpty else { return [] }
            let first = #choose(from: remaining) { _ in true }
            return [first] + ordered(remaining.subtracting(Set([first])))
        }
        return ordered(operations)
    }

    // MARK: - Util

    /// Util's `Index`: the first position of `element` in `sequence`.
    @TLAName("Index")
    private static func index<Element: Hashable>(_ sequence: [Element], _ element: Element) -> Int {
        #choose(from: 0..<sequence.count) { position in sequence[position] == element }
    }

    /// Util's `ReduceSeq`, Functions' `FoldFunction`: TLC chooses the first index first, so the fold combines
    /// `sequence[0]` with the fold of the rest.
    @TLAName("ReduceSeq")
    private static func reduceSequence<Element, Result>(
        _ combine: (Element, Result) -> Result, _ sequence: [Element], _ initial: Result
    ) -> Result {
        sequence.foldRight(initial) { element, result in combine(element, result) }
    }

    /// Util's `INTERSECTION`: the members every set holds.
    @TLAName("INTERSECTION")
    private static func intersection<Element: Hashable>(_ sets: Set<Set<Element>>) -> Set<Element> {
        let union = Set(sets.flatMap { set in set })
        return union.filter { member in sets.allSatisfy { set in set.contains(member) } }
    }

    /// Util's `PermSeqs`: every ordering of `members`, each as a sequence.
    @TLAName("PermSeqs")
    private static func permutations<Element: Hashable>(_ members: Set<Element>) -> Set<[Element]> {
        func perms(_ remaining: Set<Element>) -> Set<[Element]> {
            guard !remaining.isEmpty else { return Set([[]]) }
            return Set(remaining.flatMap { last in
                perms(remaining.subtracting(Set([last]))).map { ordering in ordering + [last] }
            })
        }
        return perms(members)
    }

    // MARK: - ClientCentric

    private static func executionStates(_ execution: [ExecutionElement]) -> [[Key: Value]] {
        execution.map { element in element.parentState }
    }

    private static func parentState(_ execution: [ExecutionElement], _ transaction: [Operation]) -> [Key: Value] {
        let position = #choose(from: 0..<execution.count) { index in execution[index].transaction == transaction }
        return execution[position].parentState
    }

    private static func earlierInTransaction(_ transaction: [Operation], _ first: Operation, _ second: Operation) -> Bool {
        index(transaction, first) < index(transaction, second)
    }

    private static func beforeOrEqualInExecution(
        _ execution: [ExecutionElement], _ first: [Key: Value], _ second: [Key: Value]
    ) -> Bool {
        let states = executionStates(execution)
        return index(states, first) <= index(states, second)
    }

    @TLAName("ReadStates")
    private static func readStates(
        _ execution: [ExecutionElement], _ operation: Operation, _ transaction: [Operation]
    ) -> Set<[Key: Value]> {
        let parent = parentState(execution, transaction)
        return Set(executionStates(execution)).filter { state in
            beforeOrEqualInExecution(execution, state, parent)
                && (state[operation.key]! == operation.value
                    || transaction.contains { write in
                        write.op == .write && write.key == operation.key && write.value == operation.value
                            && earlierInTransaction(transaction, write, operation)
                    }
                    || operation.op == .write)
        }
    }

    @TLAName("Complete")
    private static func complete(_ execution: [ExecutionElement], _ transaction: [Operation], _ state: [Key: Value]) -> Bool {
        let operationReadStates = Set(transaction.map { operation in readStates(execution, operation, transaction) })
        let parent = parentState(execution, transaction)
        let emptyTransactionReadStates = Set(executionStates(execution)).filter { earlier in
            beforeOrEqualInExecution(execution, earlier, parent)
        }
        return intersection(operationReadStates.union(Set([emptyTransactionReadStates]))).contains(state)
    }

    @TLAName("WriteSet")
    private static func writeSet(_ transaction: [Operation]) -> Set<Key> {
        Set(transaction.filter { operation in operation.op == .write }.map { operation in operation.key })
    }

    @TLAName("NoConf")
    private static func noConflict(_ execution: [ExecutionElement], _ transaction: [Operation], _ state: [Key: Value]) -> Bool {
        let parent = parentState(execution, transaction)
        let delta = Set(parent.keys).filter { key in parent[key]! != state[key]! }
        return delta.intersection(writeSet(transaction)).isEmpty
    }

    /// ClientCentric's `effects`: the state after the transaction's writes.
    private static func stateAfter(_ state: [Key: Value], _ transaction: [Operation]) -> [Key: Value] {
        reduceSequence({ operation, newState in
            operation.op == .write
                ? Dictionary(uniqueKeysWithValues: newState.keys.map { key in
                    (key, key == operation.key ? operation.value : newState[key]!)
                })
                : newState
        }, transaction, state)
    }

    private static func executions(_ initialState: [Key: Value], _ transactions: Set<[Operation]>) -> Set<[ExecutionElement]> {
        let accumulator = ExecutionAccumulator(execution: [], nextState: initialState)
        return Set(permutations(transactions).map { ordering in
            reduceSequence({ transaction, accumulated in
                ExecutionAccumulator(
                    execution: accumulated.execution
                        + [ExecutionElement(parentState: accumulated.nextState, transaction: transaction)],
                    nextState: stateAfter(accumulated.nextState, transaction))
            }, ordering, accumulator).execution
        })
    }

    private static func satisfyIsolationLevel(
        _ initialState: [Key: Value], _ transactions: Set<[Operation]>,
        _ commitTest: ([Operation], [ExecutionElement]) -> Bool
    ) -> Bool {
        executions(initialState, transactions).contains { execution in
            transactions.allSatisfy { transaction in commitTest(transaction, execution) }
        }
    }

    @TLAName("CT_SI")
    private static func snapshotIsolationCommitTest(_ transaction: [Operation], _ execution: [ExecutionElement]) -> Bool {
        Set(executionStates(execution)).contains { state in
            complete(execution, transaction, state) && noConflict(execution, transaction, state)
        }
    }

    /// ClientCentric's `SnapshotIsolation`.
    private static func satisfiesSnapshotIsolation(_ initialState: [Key: Value], _ transactions: Set<[Operation]>) -> Bool {
        satisfyIsolationLevel(initialState, transactions, snapshotIsolationCommitTest)
    }

    // MARK: - Transactions

    @Fair @TLAName("KVsnap") @Process
    private static func transaction(@In(\Self.transactions) id: Transaction) async throws {
        try await start(id)
        try await read(id)
        try await update(id)
        try await commit(id)
    }

    @TLAName("START")
    @Step private mutating func start(_ id: Transaction) throws {
        tx.insert(id)
        snapshotStore[id] = store
        let reads = try #oneOf(Set.all(subsetsOf: Self.keys).filter { !$0.isEmpty })
        let writes = try #oneOf(Set.all(subsetsOf: Self.keys).filter { !$0.isEmpty })
        readKeys[id] = reads
        writeKeys[id] = writes
    }

    @TLAName("READ")
    @Step private mutating func read(_ id: Transaction) {
        let reads = Set(readKeys[id]!.map { key in Operation(op: .read, key: key, value: snapshotStore[id]![key]!) })
        ops[id]!.append(contentsOf: Self.sequence(of: reads))
    }

    @TLAName("UPDATE")
    @Step private mutating func update(_ id: Transaction) {
        let writes = writeKeys[id]!
        let previous = snapshotStore[id]!
        let value = Self.transactionValue(id)
        snapshotStore[id] = Dictionary(uniqueKeysWithValues: Self.keys.map { key in
            (key, writes.contains(key) ? value : previous[key]!)
        })
    }

    @TLAName("COMMIT")
    @Step private mutating func commit(_ id: Transaction) {
        let writes = writeKeys[id]!
        if missed[id]!.intersection(writes).isEmpty {
            let stillOpen = tx.subtracting(Set([id]))
            tx = stillOpen
            missed = Dictionary(uniqueKeysWithValues: Self.transactionIDs.map { other in
                (other, stillOpen.contains(other) ? missed[other]!.union(writes) : missed[other]!)
            })
            let snapshot = snapshotStore[id]!
            store = Dictionary(uniqueKeysWithValues: Self.keys.map { key in
                (key, writes.contains(key) ? snapshot[key]! : store[key]!)
            })
            let value = Self.transactionValue(id)
            let changes = Set(writes.map { key in Operation(op: .write, key: key, value: value) })
            ops[id]!.append(contentsOf: Self.sequence(of: changes))
        }
    }

    @TLAName("TxId") @Symmetry var transactionSymmetry: Set<Transaction> { Set(Transaction.allCases) }

    @TLAName("SnapshotIsolation") @Invariant var snapshotIsolation: Bool {
        Self.satisfiesSnapshotIsolation(Self.initialState(Self.keys), Set(ops.values))
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(store.keys) == Self.keys && Self.keys.allSatisfy { key in Self.values.contains(store[key]!) }
            && tx.isSubset(of: Self.transactionIDs) && Set(missed.keys) == Self.transactionIDs
            && Self.transactionIDs.allSatisfy { transaction in missed[transaction]!.isSubset(of: Self.keys) }
    }

    @TLAName("Termination") @Temporal var termination: TemporalProperty {
        .eventually(Self.transactionIDs.allSatisfy { id in position[id] == .finished })
    }
}

package enum KVsnapChecks {
    package typealias Run = KVsnapModel.Machine.ValidationScenario

    package static let mckVsnap = Run.run("MCKVsnap",
        checking: [.TypeOK, .SnapshotIsolation, .Termination])

    package static let scenarios = [mckVsnap]
}
