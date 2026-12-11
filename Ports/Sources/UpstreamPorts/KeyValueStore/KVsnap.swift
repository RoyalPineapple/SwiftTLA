// Transactions read and update a key-value store using snapshots.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/KeyValueStore/KVsnap.tla

import SwiftTLA
import SwiftTLAMacros
import UpstreamFormalModules

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition)
private macro ImportedModel() = #externalMacro(module: "UpstreamModelPlugin", type: "UpstreamModelPlugin.ModelMacro")

/// The bounded KeyValueStore snapshot-isolation model from the upstream
/// PlusCal corpus.
///
/// `ops` deliberately remains process-local.  `family(for:)` is used only by
/// the published cross-transaction invariant, where the upstream model reads
/// the complete generated local function through `Range(ops)`.
@ImportedModel
package enum KVsnapModel {
    package enum Key: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case k1, k2

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let rawValue) = formalValue else { return nil }
            self.init(rawValue: rawValue)
        }
    }

    package enum Transaction: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case t1, t2, t3

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let rawValue) = formalValue else { return nil }
            self.init(rawValue: rawValue)
        }
    }

    package enum NoValue: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case noVal = "NoVal"

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let rawValue) = formalValue else { return nil }
            self.init(rawValue: rawValue)
        }
    }

    package enum OperationKind: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case read, write
    }

    package typealias Value = OneOf<Transaction, NoValue>

    package struct Operation: Hashable, Sendable, FormalCollectionElement {
        package let op: OperationKind
        package let key: Key
        package let value: Value
    }

    package struct State {
        package var store: FormalDictionary<Key, Value>
        package var tx: FormalSet<Transaction> = FormalSet<Transaction>()
        package var missed: FormalDictionary<Transaction, FormalSet<Key>>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("START") case start(process: Transaction)
        @TLAName("READ") case read(process: Transaction)
        @TLAName("UPDATE") case update(process: Transaction)
        @TLAName("COMMIT") case commit(process: Transaction)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "KVsnap") { (scope: SpecificationScope) in
            Extends(.integers, .sequences, .finiteSets)
            Import(KeyValueStoreUtil.module)

            Constant("k1", Key.k1)
            Constant("k2", Key.k2)
            Constant("t1", Transaction.t1)
            Constant("t2", Transaction.t2)
            Constant("t3", Transaction.t3)
            Constant("NoVal", NoValue.noVal)
            let keys = FormalSet<Key>([.k1, .k2])
            let transactions = FormalSet<Transaction>([.t1, .t2, .t3])
            let values = SetExpr<Value>.literal(
                Value.first(.t1), Value.first(.t2), Value.first(.t3), Value.second(.noVal))
            Symmetry("TxId", Set(Transaction.all))
            Instance("CC", of: ClientCentric.module, with: [
                ModuleArgument("Keys", value: keys),
                ModuleArgument("Values", value: values),
            ])
            FormalDefinition(
                "InitialState",
                parameters: [],
                body: FormalDictionary<Key, Value>.mapping(over: keys) { _ in Value.second(Expr<NoValue>(.noVal)) }.raw
            )
            let state = State.initially(in: scope,
                store: .value(FormalCall("InitialState")),
                missed: .value(FormalDictionary<Transaction, FormalSet<Key>>.mapping(over: transactions) { _ in FormalSet<Key>() }))
            Algorithm("KVsnap") {

                Each(Transaction.all, fairness: .weak) { selfID, process in
                    let snapshotStore: LocalVariable<FormalDictionary<Key, Value>> = process.localVar(initial: FormalCall("InitialState")
                    )
                    let read_keys: LocalVariable<FormalSet<Key>> = process.localVar(initial: FormalSet<Key>())
                    let write_keys: LocalVariable<FormalSet<Key>> = process.localVar(initial: FormalSet<Key>())
                    let ops: LocalVariable<[Operation]> = process.localVar(initial: [])

                    Do(Action.Label.start) {
                        state.tx.insert(selfID)
                        snapshotStore.set(state.store)
                        With(NonEmptySubsets(of: keys)) { reads in
                            With(NonEmptySubsets(of: keys)) { writes in
                                read_keys.set(reads.expr)
                                write_keys.set(writes.expr)
                            }
                        }
                    }

                    Do(Action.Label.read) {
                        let reads: Expr<Set<Operation>> = read_keys.expr.mapping { key in
                            ModuleCall(as: Operation.self, "CC", "r", key.expr, snapshotStore[key.expr])
                        }
                        ops.set(ops.expr.concatenating(
                                InjectiveSequence(from: reads)
                            ))
                    }

                    Do(Action.Label.update) {
                        snapshotStore.set(FormalDictionary<Key, Value>.mapping(over: keys) { key in
                            If(
                                write_keys.expr.contains(key),
                                then: Value.first(selfID.expr),
                                else: snapshotStore[key.expr]
                            )
                        })
                    }

                    Do(Action.Label.commit) {
                        If(state.missed[selfID].intersection(write_keys.expr).isEmpty) {
                            Let(state.tx.removing(selfID.expr)) { committedTransactions in
                                state.tx.set(committedTransactions.expr)
                                state.missed.set(FormalDictionary<Transaction, FormalSet<Key>>.mapping(over: transactions) { other in
                                    If(
                                        committedTransactions.expr.contains(other),
                                        then: state.missed[other.expr].union(write_keys.expr),
                                        else: state.missed[other.expr]
                                    )
                                })
                                state.store.set(FormalDictionary<Key, Value>.mapping(over: keys) { key in
                                    If(
                                        write_keys.expr.contains(key),
                                        then: snapshotStore[key.expr],
                                        else: state.store[key.expr]
                                    )
                                })
                                let writes: Expr<Set<Operation>> = write_keys.expr.mapping { key in
                                    ModuleCall(as: Operation.self, "CC", "w", key.expr, Value.first(selfID.expr))
                                }
                                ops.set(ops.expr.concatenating(
                                        InjectiveSequence(from: writes)
                                    ))
                            }
                        }
                    }

                    Invariant("SnapshotIsolation") {
                        ModuleCall(
                            as: Bool.self,
                            "CC", "SnapshotIsolation",
                            FormalCall(as: FormalDictionary<Key, Value>.self, "InitialState"),
                            Range(ops.family(for: Transaction.self))
                        )
                    }
                }

                Invariant("TypeOK") {
                    state.store.keys == keys && keys.allSatisfy { key in values.contains(state.store[key]) }
                        && state.tx.isSubset(of: transactions) && state.missed.keys == transactions
                        && transactions.allSatisfy { transaction in state.missed[transaction].isSubset(of: keys) }
                }
                Eventually("Termination", Transaction.all.allSatisfy { Finished($0) })
            }
        }
    }
}

package enum KVsnapChecks {
    package typealias Run = KVsnapModel.Machine.ValidationScenario

    package static let mckVsnap = Run.run("MCKVsnap",
        checking: [.TypeOK, .SnapshotIsolation, .Termination])

    package static let scenarios = [mckVsnap]
}
