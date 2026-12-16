import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The diagnostic the compiler gives for `source`, or nil when it compiles.
private func diagnostic(_ source: String) throws -> CompilationDiagnostic? {
    do {
        _ = try ModelSourceCompiler.parseAndVerify(try modelDeclaration(source))
        return nil
    } catch let diagnostic as CompilationDiagnostic {
        return diagnostic
    }
}

/// The message the compiler gives for `source`, from either kind of source diagnostic.
private func rejection(_ source: String) throws -> String? {
    do {
        _ = try ModelSourceCompiler.parseAndVerify(try modelDeclaration(source))
        return nil
    } catch let diagnostic as CompilationDiagnostic {
        return diagnostic.description
    } catch let diagnostic as SourceParseDiagnostic {
        return diagnostic.message
    } catch {
        return String(describing: error)
    }
}

private func chainConfiguration<Key: TLAKey>(_ a: Key, _ b: Key, _ c: Key, emptyNamespace: Bool)
    -> KeyedChains<Key>.Configuration {
    let chains = [[c, a], [], [a, c], [a], [c, a]]
    let expected = emptyNamespace ? chains : [[a, b, c, a], [a, b], [a, b, a, c], [a, b, a], [a, b, c, a]]
    return .init(namespace: emptyNamespace ? [] : [a, b], chains: chains, expected: expected,
        expectedDistinct: Set(expected))
}

private func checkChainExecution<Key: TLAKey>(_ configuration: KeyedChains<Key>.Configuration) throws {
    var machine = try KeyedChains<Key>.Machine.makeMachine(configuration: configuration)
    #expect(machine.state.chains == configuration.chains)
    #expect(machine.state.last.isEmpty && machine.state.seen.isEmpty && machine.state.visited == 0)
    for (index, expected) in configuration.expected.enumerated() {
        try machine.send(.qualify)
        #expect(machine.state.visited == index + 1)
        #expect(machine.state.last == expected)
        #expect(machine.state.seen == Set(configuration.expected.prefix(index + 1)))
        #expect(machine.state.chains == configuration.chains)
    }
    #expect(machine.state.seen == configuration.expectedDistinct)
    #expect(machine.state.seen.count == 4)
    #expect(try machine.successors(for: .qualify).isEmpty)
}

/// A model may take a key type parameter. Inside the model a key supports equality, set membership, use
/// as a dictionary key and use as a sequence element, and nothing that depends on what the keys are or
/// on the order of a set or dictionary of keys.
@Suite("A model's key type parameter")
struct KeyTypeParameterTests {
    @Test("a model generic over its keys type-checks, and its state holds the key type")
    func genericModelTypeChecks() throws {
        let compiled = try ModelSourceCompiler.parseAndVerify(try modelDeclaration(keyedVisitSource))
        let types = Dictionary(uniqueKeysWithValues: compiled.program.layout.variables.map {
            ($0.declaration.name, compiled.program.variableTypes[$0.id])
        })
        #expect(types["seen"] == .set(.parameter("Key")))
        #expect(types["last"] == .array(.parameter("Key")))
    }

    @Test("over model values the generated machine has the states counted by hand", arguments: 0...4)
    func stateCountOverModelValues(count: Int) throws {
        // Each state is a sequence of distinct keys: over three keys 1 + 3 + 6 + 6.
        #expect(keyedVisitStateCount(keys: 3) == 16)
        let machines = try KeyedVisit<SwiftTLA.ModelValue>.Machine.initialMachines(
            configuration: .init(keys: Set(SwiftTLA.ModelValue.first(count))))
        let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 1_000)
        #expect(graph.transitions.count == keyedVisitStateCount(keys: count))
    }

    @Test("a check over model values finds no violation")
    func checkOverModelValues() throws {
        let report = try KeyedVisit<SwiftTLA.ModelValue>.Machine.ValidationScenario.run(
            "three", configuration: .init(keys: Set(SwiftTLA.ModelValue.first(3))),
            checking: Set(KeyedVisit<SwiftTLA.ModelValue>.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("\(report.description)")
            return
        }
    }

    @Test("the product runs the same machine with String and Int keys")
    func runsWithStringAndIntKeys() throws {
        var names = try KeyedVisit<String>.Machine.makeMachine(configuration: .init(keys: ["Root", "Leaf"]))
        try names.send(.insert(key: "Leaf"))
        try names.send(.insert(key: "Root"))
        #expect(names.state.last == ["Leaf", "Root"] && names.state.seen == ["Root", "Leaf"])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try names.send(.insert(key: "Root")) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try names.send(.insert(key: "Other")) }

        var numbers = try KeyedVisit<Int>.Machine.makeMachine(configuration: .init(keys: [7, 9]))
        try numbers.send(.insert(key: 9))
        #expect(numbers.state.last == [9])
        let graph = try ReachabilityGraph(initialMachines: [numbers], maximumStates: 100)
        #expect(graph.transitions.count == 2)
    }

    @Test("an app's raw-value key type conforms with one empty extension and runs the machine")
    func runsWithRawValueKeys() throws {
        let root = ModuleName(rawValue: "Root"), leaf = ModuleName(rawValue: "Leaf")
        #expect(root.tlaValue == .string("Root") && ModuleName(formalValue: .string("Leaf")) == leaf)
        #expect(ModuleName.defaultValue.rawValue == "" && ModuleName.formalValueShape == .string)
        var machine = try KeyedVisit<ModuleName>.Machine.makeMachine(configuration: .init(keys: [root, leaf]))
        try machine.send(.insert(key: root))
        #expect(machine.state.last == [root])
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 100)
        #expect(graph.transitions.count == 2)
    }

    @Test("the TLA+ export declares the key set and binds it to the configured model values")
    func exportDeclaresKeys() throws {
        let model = try CompiledModel(fixtureContentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        let rendered = try model.render(configuration: KeyedVisit<SwiftTLA.ModelValue>.Configuration(keys: Set(SwiftTLA.ModelValue.first(3))))
        let module = rendered.tlaBundle
        #expect(module.tla.contains("CONSTANTS Key, keys"), "\(module.tla)")
        #expect(module.tla.contains("ASSUME keys \\in SUBSET (Key)"), "\(module.tla)")
        #expect(module.cfg.contains("CONSTANT Key = {k1, k2, k3}"), "\(module.cfg)")
        #expect(module.cfg.contains("CONSTANT keys = {k1, k2, k3}"), "\(module.cfg)")
    }

    @Test("a directive spelling keeps its identity as an authored model key")
    func exportsDirectiveNamedKey() throws {
        let key = SwiftTLA.ModelValue("NEXT")
        let configuration = KeyedVisit<SwiftTLA.ModelValue>.Configuration(keys: [key])
        var machine = try KeyedVisit<SwiftTLA.ModelValue>.Machine.makeMachine(configuration: configuration)
        try machine.send(.insert(key: key))
        #expect(machine.state.last == [key] && machine.state.seen == [key])

        let model = try CompiledModel(fixtureContentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        let bundle = try model.render(configuration: configuration).tlaBundle
        #expect(bundle.cfg.contains("CONSTANT Key = {NEXT}\n"))
        #expect(bundle.cfg.contains("CONSTANT keys = {NEXT}\n"))
    }

    @Test("TLC finds the states counted by hand, including keys with directive spellings",
          .enabled(if: pinnedTLCIsInstalled), arguments: [["k1", "k2", "k3"], ["NEXT"]])
    func tlcCountsTheStates(names: [String]) throws {
        let model = try CompiledModel(fixtureContentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
        let configuration = KeyedVisit<SwiftTLA.ModelValue>.Configuration(keys: Set(names.map(SwiftTLA.ModelValue.init)))
        let rendered = try model.render(configuration: configuration)
        let id = names == ["NEXT"] ? "keyed-visit-directive-key" : "keyed-visit"
        let (distinct, output) = try pinnedTLCDistinctStates(rendered, id: id)
        #expect(distinct == keyedVisitStateCount(keys: names.count), "\(output)")
    }

    @Test("generated key chains preserve concatenation order, empty chains, and set equality",
          arguments: [false, true])
    func runsNestedKeyChains(emptyNamespace: Bool) throws {
        // An empty string is one atom, distinct from an empty chain.
        try checkChainExecution(chainConfiguration("", "middle", "leaf", emptyNamespace: emptyNamespace))
        try checkChainExecution(chainConfiguration(SwiftTLA.ModelValue("k1"), SwiftTLA.ModelValue("k2"),
            SwiftTLA.ModelValue("k3"), emptyNamespace: emptyNamespace))
    }

    @Test("both configuration routes retain symbolic domains for key sequences and their subsets")
    func nestedKeyConfigurationDomains() throws {
        let scope = SpecificationScope()
        _ = KeyedChains<SwiftTLA.ModelValue>.Configuration._parameters.register(in: scope)
        let chains = try #require(scope.parameters.first { $0.reference.name == "chains" })
        let distinct = try #require(scope.parameters.first { $0.reference.name == "expectedDistinct" })
        let sequences = StateExpr.sequenceSet(.typeParameterValues("Key"))
        #expect(chains.domain == .sequenceSet(sequences))
        #expect(distinct.domain == .powerSet(sequences))

        let program = try CompiledModel(fixtureContentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedChains").program
        let parameter = try #require(program.layout.parameters.first { $0.reference.name == "expectedDistinct" })
        let domain = try #require(program.behavior.parameterDomains[parameter.binder])
        #expect(program.bindingTypes[parameter.binder] == .set(.array(.parameter("Key"))))
        #expect(domain.operation == .powerSet)
        #expect(domain.children.map(\.operation) == [.sequenceSet])
        #expect(domain.children.first?.children.map(\.operation) == [.typeParameterValues("Key")])
    }

    @Test("composite key inputs reference declared model-value aliases in the configured module",
          arguments: ["k3", "NEXT"])
    func exportsModelValuesInCompositeKeys(last: String) throws {
        let keys = [SwiftTLA.ModelValue("qualify"), SwiftTLA.ModelValue("k2"), SwiftTLA.ModelValue(last)]
        let configuration = chainConfiguration(keys[0], keys[1], keys[2], emptyNamespace: false)
        let model = try CompiledModel(fixtureContentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedChains")
        let rendered = try model.render(configuration: configuration)
        let bundle = rendered.tlaBundle
        let cfg = bundle.cfg.split(separator: "\n")
        let declarations = Set(bundle.tla.split(separator: "\n").filter { $0.hasPrefix("CONSTANTS ") }
            .flatMap { $0.dropFirst("CONSTANTS ".count).split(whereSeparator: { $0 == "," || $0.isWhitespace }) })
        let aliases = try keys.map { key in
            let suffix = " = \(key.name)"
            let binding = try #require(cfg.first { $0.hasPrefix("CONSTANT ") && $0.hasSuffix(suffix) })
            let alias = binding.dropFirst("CONSTANT ".count).dropLast(suffix.count)
            #expect(declarations.contains(alias))
            return alias
        }
        #expect(Set(aliases).count == 3)
        #expect(aliases[0] != "qualify")
        let assignment = "CONSTANT namespace <- "
        let namespace = try #require(cfg.first { $0.hasPrefix(assignment) }).dropFirst(assignment.count)
        #expect(bundle.tla.split(separator: "\n").contains(Substring("\(namespace) == <<\(aliases[0]), \(aliases[1])>>")))

        let selected = try rendered.selectingChecks(ModelChecks<String>(properties: ["QualificationOrder"]),
            formalPropertyNames: ["QualificationOrder": "QualificationOrder"]).tlaBundle
        #expect(selected.tla == bundle.tla)
        for (alias, key) in zip(aliases, keys) {
            #expect(selected.cfg.split(separator: "\n").filter { $0 == "CONSTANT \(alias) = \(key.name)" }.count == 1)
        }
    }

    @Test("TLC checks each ordered key chain and the final distinct set over model values",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func tlcChecksNestedKeyChains(emptyNamespace: Bool) throws {
        let configuration = chainConfiguration(SwiftTLA.ModelValue("k1"), SwiftTLA.ModelValue("k2"),
            SwiftTLA.ModelValue("k3"), emptyNamespace: emptyNamespace)
        let model = try CompiledModel(fixtureContentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedChains")
        let rendered = try model.render(configuration: configuration)
        let checks: Set<String> = ["InputChains", "QualificationOrder", "DistinctQualifications"]
        try #require(checks.isSubset(of: rendered.checkNames), "\(rendered.checkNames)")
        let (distinct, output) = try pinnedTLCDistinctStates(rendered,
            id: emptyNamespace ? "keyed-chains-empty-namespace" : "keyed-chains")
        #expect(distinct == 6, "\(output)")
    }

    @Test("a key used as a dictionary key and compared for equality type-checks")
    func dictionaryOfKeysTypeChecks() throws {
        let source = try keyedVisit(replacing: "var last: [Key] = []", with: "var last: [Key: Int] = [:]")
            .replacingOccurrences(of: "Assign(state.last, to: state.last.appending(key))",
                                  with: "Guard(state.seen.allSatisfy { other in other != key })")
            .replacingOccurrences(of: "state.last.count == state.seen.count", with: "state.last.count == 0")
        let message = try rejection(source)
        #expect(message == nil, "\(message ?? "")")
    }

    @Test("filtering and quantifying over a set of keys type-checks: none depends on order")
    func setOperationsOverKeysTypeCheck() throws {
        let source = try keyedVisit(replacing: "Guard(!state.seen.contains(key))", with: """
            Guard(!state.seen.contains(key) && !config.keys.filter { other in other != key }.contains(key)
                && config.keys.allSatisfy { other in other == key || other != key })
            """)
        let message = try rejection(source)
        #expect(message == nil, "\(message ?? "")")
    }

    @Test("a type parameter must be TLAKey and nothing more",
          arguments: [
            ("<Key: Hashable & Sendable>", "must be declared <Key: TLAKey>"),
            ("<Key>", "must be declared <Key: TLAKey>"),
            ("<Key: TLAKey & Comparable>", "no order"),
            ("<Key: Comparable & SwiftTLA.TLAKey>", "no order"),
            ("<Key: TLAKey & Numeric>", "equality only"),
            ("<Key: TLAKey> where Key: Comparable", "where clause")
          ])
    func parameterConstraints(clause: String, rule: String) throws {
        let source = try keyedVisit(replacing: "<Key: TLAKey>", with: clause)
        let message = try #require(try rejection(source), "\(clause)")
        #expect(message.contains(rule), "\(message)")
    }

    @Test("ordering keys is rejected: a key has no order",
          arguments: ["state.last[1] < key", "key >= key", "state.last[1] <= state.last[2]"])
    func orderingRejected(comparison: String) throws {
        let source = try keyedVisit(replacing: "Guard(!state.seen.contains(key))",
                                    with: "Guard(!state.seen.contains(key) && \(comparison))")
        let found = try #require(try diagnostic(source), "\(comparison)")
        #expect(found.code == .unsupportedTypeParameterOperation, "\(found)")
        #expect(found.actual.contains("type parameter Key supports equality only"), "\(found)")
    }

    @Test("arithmetic on keys is rejected: a key is not a number",
          arguments: ["key + 1 == 2", "state.last[1] - key == 0"])
    func arithmeticRejected(expression: String) throws {
        let source = try keyedVisit(replacing: "Guard(!state.seen.contains(key))",
                                    with: "Guard(!state.seen.contains(key) && \(expression))")
        let found = try #require(try diagnostic(source), "\(expression)")
        #expect(found.code == .unsupportedTypeParameterOperation, "\(found)")
        #expect(found.actual.contains("type parameter Key supports equality only"), "\(found)")
    }

    @Test("an order made by iterating a set of keys with CHOOSE is rejected: the order is the set's, which the keys do not have")
    func chooseOverKeysRejected() throws {
        let source = try keyedVisit(
            replacing: "Assign(state.last, to: state.last.appending(key))",
            with: "Assign(state.last, to: state.last.appending(Select(from: config.keys) { other in !state.seen.contains(other) }))")
        let found = try #require(try diagnostic(source))
        #expect(found.code == .orderDependentTypeParameterUse, "\(found)")
        #expect(found.actual.contains("CHOOSE over a set of Key"), "\(found)")
    }

    @Test("a random element of a set of keys is rejected: the draw depends on the set's iteration order")
    func randomElementOfKeysRejected() throws {
        let source = try keyedVisit(replacing: "Assign(state.last, to: state.last.appending(key))",
                                    with: "Assign(state.last, to: state.last.appending(RandomElement(from: config.keys)))")
        let found = try #require(try diagnostic(source))
        #expect(found.code == .orderDependentTypeParameterUse, "\(found)")
        #expect(found.actual.contains("RandomElement over a set of Key"), "\(found)")
    }

    @Test("CHOOSE and RandomElement over a set of numbers still type-check in a generic model")
    func choiceOverNumbersTypeChecks() throws {
        let source = try keyedVisit(replacing: "var last: [Key] = []", with: "var last: [Int] = []")
            .replacingOccurrences(of: "Assign(state.last, to: state.last.appending(key))", with: """
                Assign(state.last, to: state.last.appending(RandomElement(from: Set<Int>([1, 2])))
                    .appending(Select(from: Set<Int>([1, 2])) { number in number > 1 }))
                """)
            .replacingOccurrences(of: "state.last.count == state.seen.count", with: "state.last.count == 2 * state.seen.count")
        let message = try rejection(source)
        #expect(message == nil, "\(message ?? "")")
    }
}
