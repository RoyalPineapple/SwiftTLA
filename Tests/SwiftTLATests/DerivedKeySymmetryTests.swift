import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

private typealias Value = SwiftTLA.ModelValue

/// The scenario's export over `count` model values, with every invariant selected.
private func keyedVisitExport(keys count: Int) throws -> TLAModuleBundle {
    let scenario = KeyedVisit<Value>.Machine.ValidationScenario.run(
        "keys\(count)", configuration: .init(keys: Set(Value.first(count))),
        checking: Set(KeyedVisit<Value>.Machine.Property.allCases))
    return try CompiledModel(contentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        .render(validation: scenario).tlaBundle
}

private func rootedVisitExport(keys count: Int) throws -> TLAModuleBundle {
    let keys = Value.first(count)
    let scenario = RootedVisit<Value>.Machine.ValidationScenario.run(
        "rooted\(count)", configuration: .init(keys: Set(keys), first: keys[0]),
        checking: Set(RootedVisit<Value>.Machine.Property.allCases))
    return try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "RootedVisit")
        .render(validation: scenario).tlaBundle
}

/// A model generic over an equality-only key type cannot tell two keys apart unless its configuration
/// does. The export derives the classes of interchangeable keys from the configuration and gives TLC a
/// `SYMMETRY` over them for each safety-only scenario. Explicit `Symmetry(...)` stays opt-in.
@Suite("Symmetry derived from a model's key type parameter")
struct DerivedKeySymmetryTests {
    @Test("keys the configuration does not tell apart form one class: TLC permutes all of them")
    func oneClassPermutesEveryKey() throws {
        let bundle = try keyedVisitExport(keys: 3)
        #expect(bundle.cfg.contains("SYMMETRY KeySymmetry"), "\(bundle.cfg)")
        #expect(bundle.tla.contains("KeySymmetry == "), "\(bundle.tla)")
        #expect(bundle.tla.contains("Permutations(Key)"), "\(bundle.tla)")
        #expect(!bundle.tla.contains("KeySymmetryClasses"), "\(bundle.tla)")
        #expect(try declaredKeySymmetryClasses(bundle) == [["k1", "k2", "k3"]])
    }

    @Test("a key the configuration names is in no class: TLC permutes only the others")
    func distinguishedKeyIsFixed() throws {
        let bundle = try rootedVisitExport(keys: 4)
        #expect(bundle.cfg.contains("CONSTANT KeySymmetryClasses = {{k2, k3, k4}}"), "\(bundle.cfg)")
        #expect(bundle.cfg.contains("SYMMETRY KeySymmetry"), "\(bundle.cfg)")
        #expect(bundle.tla.contains("CONSTANT KeySymmetryClasses"), "\(bundle.tla)")
        #expect(!bundle.tla.contains("Permutations(Key)"), "\(bundle.tla)")
        #expect(try declaredKeySymmetryClasses(bundle) == [["k2", "k3", "k4"]])
    }

    @Test("a configuration that tells every key apart gets no symmetry")
    func everyKeyDistinguished() throws {
        // A sequence of seeds orders its keys, and a chain of successors names each key differently.
        let (k1, k2, k3) = (Value.first(3)[0], Value.first(3)[1], Value.first(3)[2])
        let scenario = KeyedClosure<Value>.Machine.ValidationScenario.run(
            "chain", configuration: .init(successors: [k1: [k2], k2: [k3], k3: []], seeds: [k1]),
            checking: Set(KeyedClosure<Value>.Machine.Property.allCases))
        let bundle = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GenericModelRunTimeFixtures.swift"), declarationNamed: "KeyedClosure")
            .render(validation: scenario).tlaBundle
        #expect(!bundle.cfg.contains("SYMMETRY"), "\(bundle.cfg)")
        #expect(!bundle.tla.contains("KeySymmetry"), "\(bundle.tla)")
    }

    @Test("keys with equal entries in a configured dictionary are interchangeable")
    func dictionaryEntriesAreCompared() throws {
        let (k1, k2) = (Value.first(2)[0], Value.first(2)[1])
        let scenario = KeyedClosure<Value>.Machine.ValidationScenario.run(
            "isolated", configuration: .init(successors: [k1: [], k2: []], seeds: []),
            checking: Set(KeyedClosure<Value>.Machine.Property.allCases))
        let bundle = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GenericModelRunTimeFixtures.swift"), declarationNamed: "KeyedClosure")
            .render(validation: scenario).tlaBundle
        #expect(try declaredKeySymmetryClasses(bundle) == [["k1", "k2"]], "\(bundle.cfg)")
    }

    @Test("a scenario that selects a temporal property gets no symmetry")
    func temporalScenarioIsUnreduced() throws {
        let model = try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "SettlingKeyedVisit")
        let configuration = SettlingKeyedVisit<Value>.Configuration(keys: Set(Value.first(3)))
        let temporal = SettlingKeyedVisit<Value>.Machine.ValidationScenario.run(
            "temporal", configuration: configuration,
            checking: Set(SettlingKeyedVisit<Value>.Machine.Property.allCases))
        let rendered = try model.render(validation: temporal).tlaBundle
        #expect(!rendered.cfg.contains("SYMMETRY"), "\(rendered.cfg)")
        let safety = SettlingKeyedVisit<Value>.Machine.ValidationScenario.run(
            "safety", configuration: configuration, checking: [.seenIsConfigured])
        #expect(try model.render(validation: safety).tlaBundle.cfg.contains("SYMMETRY KeySymmetry"))
    }

    @Test("keys that export as strings or integers get no symmetry: TLC permutes only model values")
    func nonModelValueKeysAreUnreduced() throws {
        let model = try CompiledModel(contentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        let names = KeyedVisit<String>.Machine.ValidationScenario.run(
            "names", configuration: .init(keys: ["Root", "Leaf"]),
            checking: Set(KeyedVisit<String>.Machine.Property.allCases))
        #expect(!(try model.render(validation: names).tlaBundle.cfg.contains("SYMMETRY")))
        let numbers = KeyedVisit<Int>.Machine.ValidationScenario.run(
            "numbers", configuration: .init(keys: [7, 9]),
            checking: Set(KeyedVisit<Int>.Machine.Property.allCases))
        #expect(!(try model.render(validation: numbers).tlaBundle.cfg.contains("SYMMETRY")))
    }

    @Test("a class of more than seven keys gets no symmetry: 8! permutations cost TLC more than they save")
    func classSizeLimit() throws {
        #expect(try declaredKeySymmetryClasses(keyedVisitExport(keys: 7)) == [Value.first(7).map(\.description)])
        let eight = try keyedVisitExport(keys: 8)
        #expect(!eight.cfg.contains("SYMMETRY"), "\(eight.cfg)")
    }

    @Test("a procedure's Key parameter starts at the default key, which every permutation leaves in place")
    func procedureDefaultKeyIsFixed() throws {
        let keys = Value.first(3)
        let configuration = KeyedHandoff<Value>.Configuration(keys: Set(keys))
        let scenario = KeyedHandoff<Value>.Machine.ValidationScenario.run(
            "handoff", configuration: configuration, checking: Set(KeyedHandoff<Value>.Machine.Property.allCases))
        let bundle = try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "KeyedHandoff")
            .render(validation: scenario).tlaBundle
        #expect(bundle.tla.contains(Value.defaultValue.description), "\(bundle.tla)")
        let classes = try #require(try declaredKeySymmetryClasses(bundle), "\(bundle.cfg)")
        #expect(classes == [["k1", "k2", "k3"]])
        let found = try firstNonCommutingRenaming(
            KeyedHandoff<Value>.Machine.initialMachines(configuration: configuration),
            group: permutations(preserving: classes),
            checking: .init(properties: Set(KeyedHandoff<Value>.Machine.Property.allCases), checkDeadlock: false))
        #expect(found == nil, "\(found ?? "")")
    }

    @Test("every derived permutation commutes with the generated machine's steps", arguments: [2, 3, 4])
    func derivedGroupCommutesWithKeyedVisit(count: Int) throws {
        let classes = try #require(try declaredKeySymmetryClasses(keyedVisitExport(keys: count)))
        let found = try firstNonCommutingRenaming(
            KeyedVisit<Value>.Machine.initialMachines(configuration: .init(keys: Set(Value.first(count)))),
            group: permutations(preserving: classes),
            checking: .init(properties: Set(KeyedVisit<Value>.Machine.Property.allCases), checkDeadlock: false))
        #expect(found == nil, "\(found ?? "")")
    }

    @Test("every derived permutation commutes with the steps of a model with a distinguished key")
    func derivedGroupCommutesWithRootedVisit() throws {
        let keys = Value.first(4)
        let classes = try #require(try declaredKeySymmetryClasses(rootedVisitExport(keys: 4)))
        let machines = try RootedVisit<Value>.Machine.initialMachines(configuration: .init(keys: Set(keys), first: keys[0]))
        let checking = ModelChecks<RootedVisit<Value>.Machine.Property>(
            properties: Set(RootedVisit<Value>.Machine.Property.allCases), checkDeadlock: false)
        let found = try firstNonCommutingRenaming(machines, group: permutations(preserving: classes), checking: checking)
        #expect(found == nil, "\(found ?? "")")
        // The witness is not vacuous: the full group over Key moves `first` and does not commute.
        let full = try firstNonCommutingRenaming(machines, group: permutations(preserving: [keys.map(\.description)]),
                                                 checking: checking)
        #expect(full != nil)
    }
}
