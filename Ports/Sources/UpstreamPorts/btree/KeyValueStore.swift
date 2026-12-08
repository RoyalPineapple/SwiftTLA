// Clients issue reads, inserts, and updates against the key-value interface of the B-tree
// example.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/btree/kvstore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum KeyValueStoreModel {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a = "A", b = "B", c = "C"
        case x = "X", y = "Y", z = "Z", nilValue = "NIL"
        case missing, ok, error, get, insert, update, delete

        package static var defaultValue: Self { .nilValue }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue {
            switch self {
            case .x, .y, .z, .nilValue: .constant(rawValue)
            case .a, .b, .c, .missing, .ok, .error, .get, .insert, .update, .delete: .string(rawValue)
            }
        }
    }

    package enum Phase: String, CaseIterable { case ready, working }
    package typealias Arguments = OneOf<Atom, [Atom]>
    package struct Configuration {
        @TLAName("Keys") package let keys: FormalSet<Atom>
        @TLAName("Vals") package let values: FormalSet<Atom>
        @TLAName("NIL") package let noResult: Atom
        @TLAName("MISSING") package let missingValue: Atom
    }

    package struct State {
        @TLAName("op") package var operation: Atom
        @TLAName("args") package var arguments: Arguments
        @TLAName("ret") package var result: Atom
        @TLAName("dict") package var entries: FormalDictionary<Atom, Atom>
        @TLAName("state") package var phase: Phase = Phase.ready
    }

    package enum Action: Hashable, Sendable {
        @TLAName("GetReq") case getRequest(key: Atom)
        @TLAName("GetResp") case getResponse
        @TLAName("InsertReq") case insertRequest(key: Atom, value: Atom)
        @TLAName("InsertResp") case insertResponse
        @TLAName("UpdateReq") case updateRequest(key: Atom, value: Atom)
        @TLAName("UpdateResp") case updateResponse
        @TLAName("DeleteReq") case deleteRequest(key: Atom)
        @TLAName("DeleteResp") case deleteResponse
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "kvstore") { (scope: SpecificationScope, config: Configuration.Fields) in
            let keys = config.keys
            let values = config.values
            let noResult = config.noResult
            let missingValue = config.missingValue
            let ops = Set<Atom>([.get, .insert, .delete, .update])
            Assume(!values.contains(missingValue))
            Assume(!values.contains(noResult) && !ops.contains(noResult) && noResult != missingValue)

            let state = State.initially(in: scope,
                operation: .value(noResult), arguments: .value(Arguments.first(noResult)), result: .value(noResult),
                entries: .value(FormalDictionary<Atom, Atom>.mapping(over: keys) { _ in missingValue }))
            let empty = [Atom]()
            let arguments = state.arguments.assuming(Array<Atom>.self)

            Do(Action.Label.getRequest, over: keys) { key in
                Guard(state.phase == Phase.ready)
                state.operation.set(Atom.get)
                state.arguments.set(Arguments.second(empty.expr.appending(key)))
                state.result.set(noResult)
                state.phase.set(Phase.working)
            }
            Do(Action.Label.getResponse) {
                Guard(state.operation == Atom.get)
                state.result.set(state.entries[arguments[1]])
                state.phase.set(Phase.ready)
            }
            Do(Action.Label.insertRequest, over: keys, values) { key, value in
                Guard(state.phase == Phase.ready)
                state.operation.set(Atom.insert)
                state.arguments.set(Arguments.second(empty.expr.appending(key).appending(value)))
                state.result.set(noResult)
                state.phase.set(Phase.working)
            }
            Do(Action.Label.insertResponse) {
                Guard(state.operation == Atom.insert && state.phase == Phase.working)
                let absent = state.entries[arguments[1]] == missingValue
                state.result.set(If(absent, then: Atom.ok, else: Atom.error))
                state.entries[arguments[1]].set(If(absent, then: arguments[2], else: state.entries[arguments[1]]))
                state.phase.set(Phase.ready)
            }
            Do(Action.Label.updateRequest, over: keys, values) { key, value in
                Guard(state.phase == Phase.ready)
                state.operation.set(Atom.update)
                state.arguments.set(Arguments.second(empty.expr.appending(key).appending(value)))
                state.result.set(noResult)
                state.phase.set(Phase.working)
            }
            Do(Action.Label.updateResponse) {
                Guard(state.operation == Atom.update)
                let present = values.contains(state.entries[arguments[1]])
                state.result.set(If(present, then: Atom.ok, else: Atom.error))
                state.entries[arguments[1]].set(If(present, then: arguments[2], else: state.entries[arguments[1]]))
                state.phase.set(Phase.ready)
            }
            let deleteRequest = Do(Action.Label.deleteRequest, over: keys) { key in
                Guard(state.phase == Phase.ready)
                state.operation.set(Atom.delete)
                state.arguments.set(Arguments.second(empty.expr.appending(key)))
                state.result.set(noResult)
                state.phase.set(Phase.working)
            }
            Do(Action.Label.deleteResponse) {
                Guard(state.operation == Atom.delete)
                state.result.set(Atom.ok)
                state.phase.set(Phase.ready)
                state.entries[arguments[1]].set(missingValue)
            }
            WeakFairness(deleteRequest, on: state.operation)

            Invariant("TypeOK") {
                state.arguments == Arguments.first(noResult) || keys.contains { key in
                    state.arguments == Arguments.second(empty.expr.appending(key)) || values.contains { value in
                        state.arguments == Arguments.second(empty.expr.appending(key).appending(value))
                    }
                }
                state.entries.keys == keys
                keys.allSatisfy { key in values.contains(state.entries[key]) || state.entries[key] == missingValue }
                ops.contains(state.operation) || state.operation == noResult
                values.contains(state.result) || state.result == Atom.ok || state.result == Atom.error || state.result == missingValue || state.result == noResult
                state.phase == Phase.ready || state.phase == Phase.working
            }
        }
    }
}

package enum KeyValueStoreChecks {
    package typealias Run = KeyValueStoreModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        configuration: .init(keys: [.a, .b, .c], values: [.x, .y, .z], noResult: .nilValue, missingValue: .missing),
        checking: [.TypeOK])
    package static let singleKey = Run.run("SingleKey",
        configuration: .init(keys: [.c], values: [.z], noResult: .nilValue, missingValue: .missing),
        checking: [.TypeOK])
}
