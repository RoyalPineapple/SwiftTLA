// Clients issue reads, inserts, and updates against the key-value interface of the B-tree
// example.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/btree/kvstore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "kvstore")
package struct KeyValueStoreModel {
    package enum Atom: String, CaseIterable {
        case a = "A", b = "B", c = "C"
        case x = "X", y = "Y", z = "Z", nilValue = "NIL"
        case missing, ok, error, get, insert, update, delete

        package static var defaultValue: Self { .nilValue }
        package var tlaValue: TLAValue {
            switch self {
            case .x, .y, .z, .nilValue: .constant(rawValue)
            case .a, .b, .c, .missing, .ok, .error, .get, .insert, .update, .delete: .string(rawValue)
            }
        }
    }

    package enum Phase: String, CaseIterable { case ready, working }
    package typealias Arguments = OneOf<Atom, [Atom]>

    @TLAName("Keys") package let keys: Set<Atom>
    @TLAName("Vals") package let values: Set<Atom>
    @TLAName("NIL") package let noResult: Atom
    @TLAName("MISSING") package let missingValue: Atom

    @TLAName("op") private(set) package var operation: Atom
    @TLAName("args") private(set) package var arguments: Arguments
    @TLAName("ret") private(set) package var result: Atom
    @TLAName("dict") private(set) package var entries: [Atom: Atom]
    @TLAName("state") private(set) package var phase: Phase = .ready

    static let operations = Set([Atom.get, Atom.insert, Atom.delete, Atom.update])

    init(keys: Set<Atom>, values: Set<Atom>, noResult: Atom, missingValue: Atom) {
        self.keys = keys
        self.values = values
        self.noResult = noResult
        self.missingValue = missingValue
        operation = noResult
        arguments = Arguments.first(noResult)
        result = noResult
        entries = Dictionary(uniqueKeysWithValues: keys.map { key in (key, missingValue) })
    }

    @Assumption var missingIsDistinct: Bool { !values.contains(missingValue) }
    @Assumption var noResultIsDistinct: Bool {
        !values.contains(noResult) && !Self.operations.contains(noResult) && noResult != missingValue
    }

    @TLAName("GetReq") @Action mutating func getRequest(@In(\Self.keys) key: Atom) throws {
        try require(phase == .ready)
        operation = .get
        arguments = Arguments.second([key])
        result = noResult
        phase = .working
    }

    @TLAName("GetResp") @Action mutating func getResponse() throws {
        try require(operation == .get)
        let values = arguments.secondValue!
        result = entries[values[0]]!
        phase = .ready
    }

    @TLAName("InsertReq") @Action mutating func insertRequest(@In(\Self.keys) key: Atom, @In(\Self.values) value: Atom) throws {
        try require(phase == .ready)
        operation = .insert
        arguments = Arguments.second([key, value])
        result = noResult
        phase = .working
    }

    @TLAName("InsertResp") @Action mutating func insertResponse() throws {
        try require(operation == .insert && phase == .working)
        let args = arguments.secondValue!
        let absent = entries[args[0]]! == missingValue
        result = absent ? Atom.ok : Atom.error
        entries[args[0]] = absent ? args[1] : entries[args[0]]!
        phase = .ready
    }

    @TLAName("UpdateReq") @Action mutating func updateRequest(@In(\Self.keys) key: Atom, @In(\Self.values) value: Atom) throws {
        try require(phase == .ready)
        operation = .update
        arguments = Arguments.second([key, value])
        result = noResult
        phase = .working
    }

    @TLAName("UpdateResp") @Action mutating func updateResponse() throws {
        try require(operation == .update)
        let args = arguments.secondValue!
        let present = values.contains(entries[args[0]]!)
        result = present ? Atom.ok : Atom.error
        entries[args[0]] = present ? args[1] : entries[args[0]]!
        phase = .ready
    }

    @Fair(on: \Self.operation) @TLAName("DeleteReq") @Action mutating func deleteRequest(@In(\Self.keys) key: Atom) throws {
        try require(phase == .ready)
        operation = .delete
        arguments = Arguments.second([key])
        result = noResult
        phase = .working
    }

    @TLAName("DeleteResp") @Action mutating func deleteResponse() throws {
        try require(operation == .delete)
        result = .ok
        phase = .ready
        entries[arguments.secondValue![0]] = missingValue
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        (arguments == Arguments.first(noResult) || keys.contains { key in
            arguments == Arguments.second([key]) || values.contains { value in arguments == Arguments.second([key, value]) }
        }) && Set(entries.keys) == keys
            && keys.allSatisfy { key in values.contains(entries[key]!) || entries[key]! == missingValue }
            && (Self.operations.contains(operation) || operation == noResult)
            && (values.contains(result) || result == .ok || result == .error || result == missingValue || result == noResult)
            && (phase == .ready || phase == .working)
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
