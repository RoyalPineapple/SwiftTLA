import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// The predicate for each value type, with the prefix `T`.
private func predicate(_ type: CompiledValueType, configuredIntegers: Bool = false,
                       enumerations: [String: Set<CompiledValue>] = [:]) throws -> String? {
    var needs: TypeOKPredicate.Needs = []
    return try TypeOKPredicate(prefix: "T", configuredIntegers: configuredIntegers, enumerations: enumerations) { member in
        switch member {
        case .string(let text): .string(text)
        case .integer(let number): .int(number)
        default: nil
        }
    }.predicate("x", type, needs: &needs)
}

private var authoredStorageSource: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("AuthoredStorageFixtures.swift")
}

/// Every TLC run of an exported model checks a `TypeOK` invariant written from the resolved types of the
/// state variables: the types Swift's type checker proved the generated machine keeps. A translation that
/// changes a value's shape or range breaks it.
@Suite("The export states the types of the state variables as an invariant")
struct ExportedTypeOKTests {
    @Test("each value type gives a predicate, never a set to enumerate",
          arguments: [
            (CompiledValueType.int, "x \\in Int"),
            (.bool, "x \\in BOOLEAN"),
            (.string, "x \\in STRING"),
            (.parameter("Key"), "x \\in Key"),
            (.finite([.string("b"), .string("a")]), "x \\in {\"a\", \"b\"}"),
            (.finite([.integer(2), .integer(10)]), "x \\in {10, 2}"),
            (.set(.int), "\\A T0 \\in x : T0 \\in Int"),
            (.array(.bool), "DOMAIN x = 1..Len(x) /\\ \\A T0 \\in DOMAIN x : (x[T0] \\in BOOLEAN)"),
            (.array(.modelValue), "DOMAIN x = 1..Len(x)"),
            (.dictionary(.parameter("Key"), .set(.string)),
             "\\A T0 \\in DOMAIN x : (T0 \\in Key) /\\ (\\A T1 \\in x[T0] : T1 \\in STRING)"),
            (.record([.init(name: "count", type: .int), .init(name: "label", type: .string)]),
             "DOMAIN x = {\"count\", \"label\"} /\\ (x[\"count\"] \\in Int) /\\ (x[\"label\"] \\in STRING)"),
            (.record([.init(name: "items", type: .array(.bool))]),
             #"DOMAIN x = {"items"} /\ (DOMAIN x["items"] = 1..Len(x["items"]) /\ \A T0 \in DOMAIN x["items"] : (x["items"][T0] \in BOOLEAN))"#),
            (.tuple([.bool, .modelValue]), "DOMAIN x = {1, 2} /\\ (x[1] \\in BOOLEAN)"),
            (.tuple([.array(.bool)]),
             "DOMAIN x = {1} /\\ (DOMAIN x[1] = 1..Len(x[1]) /\\ \\A T0 \\in DOMAIN x[1] : (x[1][T0] \\in BOOLEAN))")
          ])
    func predicateForEachType(type: CompiledValueType, expected: String) throws {
        let actual = try predicate(type)
        #expect(actual == expected, "Rendered predicate \(actual ?? "<nil>")")
    }

    @Test("a type whose rendered form depends on more than the type gives no conjunct",
          arguments: [CompiledValueType.modelValue, .unknown, .union([.int, .string]), .oneOf(.int, .string),
                      .set(.modelValue), .dictionary(.modelValue, .modelValue), .named("Missing")])
    func noConjunct(type: CompiledValueType) throws {
        #expect(try predicate(type) == nil)
    }

    @Test("configured Int64 integers are not TLA+ integers: an integer gives no conjunct")
    func configuredIntegers() throws {
        #expect(try predicate(.int, configuredIntegers: true) == nil)
        #expect(try predicate(.finite([.integer(1), .integer(2)]), configuredIntegers: true) == nil)
        #expect(try predicate(.array(.int), configuredIntegers: true) == "DOMAIN x = 1..Len(x)")
    }

    @Test("a named enumeration gives membership in its cases")
    func namedEnumeration() throws {
        #expect(try predicate(.named("Node"), enumerations: ["Node": [.string("a"), .string("b")]]) == "x \\in {\"a\", \"b\"}")
    }

    @Test("the export writes TypeOK for a model with records, dictionaries and enumerations, and selects it")
    func authoredStorageTypeOK() throws {
        let rendered = try CompiledModel(contentsOf: authoredStorageSource, declarationNamed: "AuthoredStorageModel").render()
        let module = rendered.tlaBundle
        let lines = module.tla.split(separator: "\n").map(String.init)
        let start = try #require(lines.firstIndex(of: "TypeOK =="), "\(module.tla)")
        let conjuncts = lines[(start + 1)...].prefix { $0.hasPrefix("    /\\ ") }
        #expect(conjuncts.count == 3, "\(module.tla)")
        let note = try #require(conjuncts.first { $0.contains("note") }, "\(module.tla)")
        #expect(note.contains("DOMAIN note = {\"count\", \"label\"}"), "\(note)")
        #expect(note.contains("note[\"label\"] \\in STRING"), "\(note)")
        let links = try #require(conjuncts.first { $0.contains("links") }, "\(module.tla)")
        #expect(links.contains("\\in {\"a\", \"b\"}"), "\(links)")
        #expect(module.cfg.contains("INVARIANT TypeOK"), "\(module.cfg)")
        #expect(rendered.intrinsicInvariantNames.contains("TypeOK"))
    }

    @Test("TypeOK of a model generic over its keys states membership in the key set")
    func keyedVisitTypeOK() throws {
        let model = try CompiledModel(contentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        let rendered = try model.render(configuration: KeyedVisit<SwiftTLA.ModelValue>.Configuration(keys: Set(SwiftTLA.ModelValue.first(3))))
        let module = rendered.tlaBundle
        #expect(module.tla.contains("""
            TypeOK ==
                /\\ \\A __SwiftTLATypeOK0 \\in seen : __SwiftTLATypeOK0 \\in Key
                /\\ DOMAIN last = 1..Len(last) /\\ \\A __SwiftTLATypeOK0 \\in DOMAIN last : (last[__SwiftTLATypeOK0] \\in Key)
            """), "\(module.tla)")
        // `Len` comes from the module's own EXTENDS: the root module instances no module.
        #expect(!module.tla.contains("INSTANCE"), "\(module.tla)")
    }

    @Test("every scenario selects TypeOK, including one that selects no other check")
    func everyScenarioSelectsTypeOK() throws {
        let model = try CompiledModel(contentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        let scenario = KeyedVisit<SwiftTLA.ModelValue>.Machine.ValidationScenario.run(
            "none", configuration: .init(keys: Set(SwiftTLA.ModelValue.first(2))), checking: [], deadlock: nil)
        let rendered = try model.render(validation: scenario)
        #expect(rendered.tlaBundle.cfg.contains("INVARIANT TypeOK"), "\(rendered.tlaBundle.cfg)")
        let selected = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        #expect(selected.cfg.contains("INVARIANT TypeOK"), "\(selected.cfg)")
    }
}
