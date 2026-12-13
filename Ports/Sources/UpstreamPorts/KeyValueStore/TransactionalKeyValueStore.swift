// Transactions take snapshots. A commit succeeds only if no concurrent commit touched its writes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/KeyValueStore/KeyValueStore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TransactionalKeyValueStoreModel {
    package enum Key: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case k1, k2, k3
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Transaction: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case t1, t2, t3
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Value: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case v1, v2, v3, absent = "NoVal"
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Key") package let keys: FormalSet<Key>
        @TLAName("Val") package let values: FormalSet<Value>
        @TLAName("TxId")
        @TLADomain(FormalSet<FormalSet<Transaction>>([[.t1, .t2, .t3], [.t1, .t2], [.t2, .t3]]))
        package let transactions: FormalSet<Transaction>
    }

    package struct State {
        package var store: FormalDictionary<Key, Value>
        @TLAName("tx") package var openTransactions: FormalSet<Transaction> = FormalSet<Transaction>()
        @TLAName("snapshotStore") package var snapshots: FormalDictionary<Transaction, FormalDictionary<Key, Value>>
        package var written: FormalDictionary<Transaction, FormalSet<Key>>
        package var missed: FormalDictionary<Transaction, FormalSet<Key>>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("OpenTx") case open(transaction: Transaction)
        @TLAName("Next") case advanceOpenTransaction
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCKVS") { (scope: SpecificationScope, config: Configuration.Fields) in
            Assume(!config.values.contains(Value.absent))
            let emptyStore = FormalDictionary<Key, Value>.mapping(over: config.keys) { _ in Value.absent.expr }
            let emptyLog = FormalDictionary<Transaction, FormalSet<Key>>.mapping(over: config.transactions) { _ in FormalSet<Key>() }
            let state = State.initially(in: scope,
                store: .value(emptyStore),
                snapshots: .value(FormalDictionary<Transaction, FormalDictionary<Key, Value>>.mapping(over: config.transactions) { _ in emptyStore }),
                written: .value(emptyLog),
                missed: .value(emptyLog))

            Do(Action.Label.open, over: config.transactions) { transaction in
                Guard(!state.openTransactions.contains(transaction))
                state.openTransactions.insert(transaction)
                state.snapshots[transaction].set(state.store)
            }

            // The published Next chooses an open transaction internally for every remaining operation.
            Do(Action.Label.advanceOpenTransaction) {
                With(state.openTransactions) { transaction in
                    Either {
                        When(true) {
                            With(config.keys) { key in
                                With(config.values) { value in
                                    // Add and Update both write a different value and mark the same key.
                                    Guard(state.snapshots[transaction][key] != value)
                                    state.snapshots[transaction].set(state.snapshots[transaction].updating(key, to: value))
                                    state.written[transaction].insert(key)
                                }
                            }
                        }
                        When(true) {
                            With(config.keys) { key in
                                Guard(state.snapshots[transaction][key] != Value.absent)
                                state.snapshots[transaction].set(state.snapshots[transaction].updating(key, to: Value.absent.expr))
                                state.written[transaction].insert(key)
                            }
                        }
                        When(true) {
                            state.openTransactions.remove(transaction)
                            state.snapshots[transaction].set(emptyStore)
                            state.written[transaction].set(FormalSet<Key>())
                            state.missed[transaction].set(FormalSet<Key>())
                        }
                        When(state.missed[transaction].intersection(state.written[transaction]).isEmpty) {
                            state.store.set(FormalDictionary<Key, Value>.mapping(over: config.keys) { key in
                                If(state.written[transaction].contains(key), then: state.snapshots[transaction][key], else: state.store[key])
                            })
                            state.missed.set(FormalDictionary<Transaction, FormalSet<Key>>.mapping(over: config.transactions) { other in
                                If(other != transaction && state.openTransactions.contains(other), then: state.missed[other].union(state.written[transaction]), else: FormalSet<Key>())
                            })
                            state.openTransactions.remove(transaction)
                            state.snapshots[transaction].set(emptyStore)
                            state.written[transaction].set(FormalSet<Key>())
                        }
                    }
                }
            }

            let transactionSymmetry = Symmetry(config.transactions)
            transactionSymmetry
            let stores = Functions(from: config.keys, to: config.values.inserting(Value.absent))
            Invariant("TypeInvariant") {
                stores.contains(state.store) && state.openTransactions.isSubset(of: config.transactions)
                    && state.snapshots.keys == config.transactions
                    && config.transactions.allSatisfy { transaction in stores.contains(state.snapshots[transaction]) }
                    && Functions(from: config.transactions, to: Subsets(of: config.keys)).contains(state.written)
                    && Functions(from: config.transactions, to: Subsets(of: config.keys)).contains(state.missed)
            }
            Invariant("TxLifecycle") {
                state.openTransactions.allSatisfy { transaction in
                    config.keys.allSatisfy { key in
                        state.store[key] == state.snapshots[transaction][key] || state.written[transaction].contains(key) || state.missed[transaction].contains(key)
                    }
                }
                config.transactions.subtracting(state.openTransactions).allSatisfy { transaction in
                    config.keys.allSatisfy { key in state.snapshots[transaction][key] == Value.absent }
                        && state.written[transaction].isEmpty && state.missed[transaction].isEmpty
                }
            }
        }
    }
}

package enum TransactionalKeyValueStoreChecks {
    package typealias Run = TransactionalKeyValueStoreModel.Machine.ValidationScenario

    package static var scenarios: [Run] {
        get throws {
            try [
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
