// Transactions take snapshots. A commit succeeds only if no concurrent commit touched its writes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/KeyValueStore/KeyValueStore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCKVS") @TLAModel
package struct TransactionalKeyValueStoreModel {
    package enum Key: CaseIterable { case k1, k2, k3 }
    package enum Transaction: CaseIterable { case t1, t2, t3 }
    package enum Value: CaseIterable {
        case v1, v2, v3
        @TLAName("NoVal") case absent
    }

    enum Operation: CaseIterable { case write, delete, abort, commit }

    @TLAName("Key") package let keys: Set<Key>
    @TLAName("Val") package let values: Set<Value>
    @TLAName("TxId")
    package let transactions: Set<Transaction>

    private(set) package var store: [Key: Value]
    @TLAName("tx") private(set) package var openTransactions: Set<Transaction> = Set<Transaction>()
    @TLAName("snapshotStore") private(set) package var snapshots: [Transaction: [Key: Value]]
    private(set) package var written: [Transaction: Set<Key>]
    private(set) package var missed: [Transaction: Set<Key>]

    var emptyStore: [Key: Value] { Self.initialStore(keys) }

    init(keys: Set<Key>, values: Set<Value>, transactions: Set<Transaction>) {
        self.keys = keys
        self.values = values
        self.transactions = transactions
        store = Self.initialStore(keys)
        snapshots = Dictionary(uniqueKeysWithValues: transactions.map { tx in (tx, Self.initialStore(keys)) })
        written = Dictionary(uniqueKeysWithValues: transactions.map { tx in (tx, Set<Key>()) })
        missed = Dictionary(uniqueKeysWithValues: transactions.map { tx in (tx, Set<Key>()) })
    }

    static func initialStore(_ keys: Set<Key>) -> [Key: Value] {
        Dictionary(uniqueKeysWithValues: keys.map { key in (key, Value.absent) })
    }

    @Assumption var valuesExcludeSentinel: Bool { !values.contains(.absent) }
    @Symmetry var transactionSymmetry: Set<Transaction> { transactions }

    @TLAName("OpenTx") @Action mutating func open(@In(\Self.transactions) transaction: Transaction) throws {
        try #when(!openTransactions.contains(transaction))
        openTransactions.insert(transaction)
        snapshots[transaction] = store
    }

    // The published Next chooses an open transaction internally for every remaining operation.
    @TLAName("Next") @Action mutating func advanceOpenTransaction() throws {
        let transaction = try #oneOf(openTransactions)
        let operation = try #oneOf(Operation.allCases)
        switch operation {
        case .write:
            let key = try #oneOf(keys)
            let value = try #oneOf(values)
            try #when(snapshots[transaction]![key]! != value)
            snapshots[transaction]![key] = value
            written[transaction]!.insert(key)
        case .delete:
            let key = try #oneOf(keys)
            try #when(snapshots[transaction]![key]! != .absent)
            snapshots[transaction]![key] = .absent
            written[transaction]!.insert(key)
        case .abort:
            openTransactions.remove(transaction)
            snapshots[transaction] = emptyStore
            written[transaction] = Set<Key>()
            missed[transaction] = Set<Key>()
        case .commit:
            try #when(missed[transaction]!.intersection(written[transaction]!).isEmpty)
            store = Dictionary(uniqueKeysWithValues: keys.map { key in
                (key, written[transaction]!.contains(key) ? snapshots[transaction]![key]! : store[key]!)
            })
            missed = Dictionary(uniqueKeysWithValues: transactions.map { other in
                (other, other != transaction && openTransactions.contains(other)
                    ? missed[other]!.union(written[transaction]!) : Set<Key>())
            })
            openTransactions.remove(transaction)
            snapshots[transaction] = emptyStore
            written[transaction] = Set<Key>()
        }
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        let storable = values.union(Set([Value.absent]))
        return Set(store.keys) == keys && keys.allSatisfy { key in storable.contains(store[key]!) }
            && openTransactions.isSubset(of: transactions)
            && Set(snapshots.keys) == transactions && transactions.allSatisfy { transaction in
                Set(snapshots[transaction]!.keys) == keys
                    && keys.allSatisfy { key in storable.contains(snapshots[transaction]![key]!) }
            }
            && Set(written.keys) == transactions && Set(missed.keys) == transactions
            && transactions.allSatisfy { transaction in written[transaction]!.isSubset(of: keys) && missed[transaction]!.isSubset(of: keys) }
    }

    @TLAName("TxLifecycle") @Invariant var lifecycle: Bool {
        openTransactions.allSatisfy { transaction in
            keys.allSatisfy { key in
                store[key]! == snapshots[transaction]![key]!
                    || written[transaction]!.contains(key) || missed[transaction]!.contains(key)
            }
        } && transactions.subtracting(openTransactions).allSatisfy { transaction in
            keys.allSatisfy { key in snapshots[transaction]![key]! == .absent }
                && written[transaction]!.isEmpty && missed[transaction]!.isEmpty
        }
    }
}

package enum TransactionalKeyValueStoreChecks {
    package typealias Run = TransactionalKeyValueStoreModel.Machine.ValidationScenario

    package static var scenarios: [Run] {
        get throws {
            [
                .run("Small",
                     configuration: .init(keys: [.k1, .k2], values: [.v1, .v2], transactions: [.t1, .t2, .t3]),
                     checking: [.TypeInvariant, .TxLifecycle]),
                .run("Medium",
                     configuration: .init(keys: [.k1, .k2, .k3], values: [.v1, .v2, .v3], transactions: [.t1, .t2]),
                     checking: [.TypeInvariant, .TxLifecycle], symmetry: .transactionSymmetry),
                .run("Large",
                     configuration: .init(keys: [.k1, .k2, .k3], values: [.v1, .v2], transactions: [.t1, .t2, .t3]),
                     checking: [.TypeInvariant, .TxLifecycle], symmetry: .transactionSymmetry),
                .run("SingleKey",
                     configuration: .init(keys: [.k2], values: [.v2], transactions: [.t2, .t3]),
                     checking: [.TypeInvariant, .TxLifecycle])
            ]
        }
    }
}
