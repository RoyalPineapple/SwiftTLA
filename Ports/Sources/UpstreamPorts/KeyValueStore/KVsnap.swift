// Transactions read and update a key-value store using snapshots.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/KeyValueStore/KVsnap.tla

import SwiftTLA
import SwiftTLAMacros
import UpstreamFormalModules

/// The bounded KeyValueStore snapshot-isolation model from the upstream PlusCal corpus.
@PortModel(named: "KVsnap")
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

    package struct Operation: Hashable, Sendable {
        package let op: OperationKind
        package let key: Key
        package let value: Value
    }

    private static let keys = Set<Key>([.k1, .k2])
    private static let transactionIDs = Set<Transaction>([.t1, .t2, .t3])
    private static let values = Set<Value>([
        Value.first(Transaction.t1), Value.first(Transaction.t2), Value.first(Transaction.t3), Value.second(NoValue.noVal)
    ])

    private(set) package var store: [Key: Value]
    private(set) package var tx: Set<Transaction>
    private(set) package var missed: [Transaction: Set<Key>]

    @Control private(set) var snapshotStore: [Transaction: [Key: Value]]
    @Control @TLAName("read_keys") private(set) var readKeys: [Transaction: Set<Key>]
    @Control @TLAName("write_keys") private(set) var writeKeys: [Transaction: Set<Key>]
    @Control private(set) var ops: [Transaction: [Operation]]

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

    @TLAInstance private var utilities: KeyValueStoreUtil.Type { KeyValueStoreUtil.self }

    @TLAInstance @TLAName("CC") private var cc: ClientCentric.Bound<Key, Value, Operation> {
        .init(Keys: Self.keys, Values: Self.values)
    }

    @TLAName("InitialState")
    private static func initialState(_ keys: Set<Key>) -> [Key: Value] {
        Dictionary(uniqueKeysWithValues: keys.map { key in (key, Value.second(NoValue.noVal)) })
    }

    private static func transactionValue(_ id: Transaction) -> Value { Value.first(id) }

    private static func sequence(of operations: Set<Operation>) -> [Operation] {
        let end = operations.count + 1
        let ordering = #choose(from: Dictionary.all(from: 1..<end, to: operations)) { candidate in
            Set(candidate.values).count == operations.count
        }
        return (1..<end).map { position in ordering[position]! }
    }

    @Fair @Process("KVsnap")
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
        let reads = Set(readKeys[id]!.map { key in cc.r(key, snapshotStore[id]![key]!) })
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
            let changes = Set(writes.map { key in cc.w(key, value) })
            ops[id]!.append(contentsOf: Self.sequence(of: changes))
        }
    }

    @TLAName("TxId") @Symmetry var transactionSymmetry: Set<Transaction> { Set(Transaction.allCases) }

    @TLAName("SnapshotIsolation") @Invariant var snapshotIsolation: Bool {
        cc.SnapshotIsolation(Self.initialState(Self.keys), FunctionOperators.range(ops))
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
