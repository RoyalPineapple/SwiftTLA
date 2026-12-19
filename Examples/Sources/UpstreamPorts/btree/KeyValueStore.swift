// Clients issue reads, inserts, and updates against the key-value interface of the B-tree
// example.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/btree/kvstore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("kvstore") @TLAModel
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
    /// Upstream `args`: NIL before the first request, then `<<key>>` or `<<key, value>>`.
    package enum Arguments: Hashable, Sendable {
        case unset
        case key(Atom)
        case entry(key: Atom, value: Atom)
    }

    @TLAName("Keys") package let keys: Set<Atom>
    @TLAName("Vals") package let values: Set<Atom>
    @TLAName("NIL") package let noResult: Atom
    @TLAName("MISSING") package let missingValue: Atom

    @TLAName("op") private(set) package var operation: Atom
    @TLAName("args") private(set) package var arguments: Arguments
    @TLAName("ret") private(set) package var result: Atom
    @TLAName("dict") private(set) package var entries: TotalMap<Atom, Atom>
    @TLAName("state") private(set) package var phase: Phase = .ready

    static let operations = Set([Atom.get, Atom.insert, Atom.delete, Atom.update])

    init(keys: Set<Atom>, values: Set<Atom>, noResult: Atom, missingValue: Atom) {
        self.keys = keys
        self.values = values
        self.noResult = noResult
        self.missingValue = missingValue
        operation = noResult
        arguments = .unset
        result = noResult
        entries = TotalMap(keys: keys, repeating: missingValue)
    }

    @Assumption var missingIsDistinct: Bool { !values.contains(missingValue) }
    @Assumption var noResultIsDistinct: Bool {
        !values.contains(noResult) && !Self.operations.contains(noResult) && noResult != missingValue
    }

    @TLAName("GetReq") @Action mutating func getRequest(@In(\Self.keys) key: Atom) throws {
        try #when(phase == .ready)
        operation = .get
        arguments = .key(key)
        result = noResult
        phase = .working
    }

    @TLAName("GetResp") @Action mutating func getResponse() throws {
        try #when(operation == .get)
        // `GetReq` stored the key with the operation.
        switch arguments {
        case .key(let key): result = entries[key]
        default: break
        }
        phase = .ready
    }

    @TLAName("InsertReq") @Action mutating func insertRequest(@In(\Self.keys) key: Atom, @In(\Self.values) value: Atom) throws {
        try #when(phase == .ready)
        operation = .insert
        arguments = .entry(key: key, value: value)
        result = noResult
        phase = .working
    }

    @TLAName("InsertResp") @Action mutating func insertResponse() throws {
        try #when(operation == .insert && phase == .working)
        // `InsertReq` stored the key and the value with the operation.
        switch arguments {
        case .entry(let key, let value):
            let absent = entries[key] == missingValue
            result = absent ? Atom.ok : Atom.error
            if absent {
                entries[key] = value
            }
        default: break
        }
        phase = .ready
    }

    @TLAName("UpdateReq") @Action mutating func updateRequest(@In(\Self.keys) key: Atom, @In(\Self.values) value: Atom) throws {
        try #when(phase == .ready)
        operation = .update
        arguments = .entry(key: key, value: value)
        result = noResult
        phase = .working
    }

    @TLAName("UpdateResp") @Action mutating func updateResponse() throws {
        try #when(operation == .update)
        // `UpdateReq` stored the key and the value with the operation.
        switch arguments {
        case .entry(let key, let value):
            let present = values.contains(entries[key])
            result = present ? Atom.ok : Atom.error
            if present {
                entries[key] = value
            }
        default: break
        }
        phase = .ready
    }

    @Fair(on: \Self.operation) @TLAName("DeleteReq") @Action mutating func deleteRequest(@In(\Self.keys) key: Atom) throws {
        try #when(phase == .ready)
        operation = .delete
        arguments = .key(key)
        result = noResult
        phase = .working
    }

    @TLAName("DeleteResp") @Action mutating func deleteResponse() throws {
        try #when(operation == .delete)
        result = .ok
        phase = .ready
        // `DeleteReq` stored the key with the operation.
        switch arguments {
        case .key(let key): entries[key] = missingValue
        default: break
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        (arguments == .unset || keys.contains { key in
            arguments == .key(key) || values.contains { value in arguments == .entry(key: key, value: value) }
        }) && Set(entries.keys) == keys
            && keys.allSatisfy { key in values.contains(entries[key]) || entries[key] == missingValue }
            && (Self.operations.contains(operation) || operation == noResult)
            && (values.contains(result) || result == .ok || result == .error || result == missingValue || result == noResult)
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
