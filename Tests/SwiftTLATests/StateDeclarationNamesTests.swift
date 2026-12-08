import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct StateDeclarationNamesTests {

    @Test("an authored initializer can read only a preceding state field")
    func requiresPrecedingInitialBinding() throws {
        func compile(reading field: String) throws -> CompiledModel {
            try CompiledModel(source: #"""
            @TLAModel
            enum InitialBindingModel {
                struct State {
                    var first: Int
                    var copy: Int
                    var last: Int
                }
                enum Action: String, CaseIterable, Sendable { case tick }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
                        let state = State.initially(in: scope, first: .value(2),
                            copy: .value(State.initial(\.\#(field))), last: .value(3))
                        Do(Action.tick) { state.copy.set(state.first) }
                    }
                }
            }
            """#, declarationNamed: "InitialBindingModel")
        }
        _ = try compile(reading: "first").render()
        for field in ["copy", "last"] {
            #expect(throws: (any Error).self) { try compile(reading: field).render() }
        }
    }

    @Test("key-path refinement mappings bind source declarations before formal renaming",
        arguments: [false, true], ["KeepsSource", "Len", "Spec"])
    func retainsRefinementSourceNames(projecting: Bool, claimName: String) throws {
        let instance: GeneratedModelInstance<FairRefinementTarget.Machine> = Instance(
            _name: "abstract", of: FairRefinementTarget.Machine.self, _typeName: "FairRefinementTarget.Machine"
        ) {
            Bind(\.N, to: 1)
        }
        func check(_ source: TLASpec, name: String, formalName: String,
                   mapping: GeneratedModelStateMapping<FairRefinementTarget.State>) throws {
            var source = source
            source.generatedModelInstances.append(instance)
            source.generatedRefinements.append(Refinement(_name: claimName, instance: instance) { mapping })
            let compilation = try source.compile()
            let variable = try #require(compilation.layout.testVariableID(named: name))
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            #expect(program.layout.generatedRefinementProperties.first?.declaration.name == claimName)
            #expect(!["Len", "Spec"].contains(try #require(program.generatedRefinements.first).name))
            let binding = try #require(program.generatedRefinements.first?.state.first)
            #expect(binding.value.expression.operation == .stateVariable(variable))
            #expect(binding.projected == projecting)
            #expect(try program.renderGeneratedModelValue(binding.value) == formalName)
        }
        // The key paths below need the State conformance that @TLAModel attaches. Swift expands
        // that macro on the first lookup of a generated State member, so name one first.
        _ = (EscapedStateNamesModel.State.fieldIdentities, BoundStateNamesModel.State.fieldIdentities)
        let escapedSource = try syntaxSource(EscapedStateNamesModel.self, in: "StateDeclarationNamesFixtures.swift")
        let renamedSource = try syntaxSource(BoundStateNamesModel.self, in: "StateDeclarationNamesFixtures.swift")
        let escaped = projecting
            ? Map(\FairRefinementTarget.State.value, from: \EscapedStateNamesModel.State.`default`, projecting: Int.self)
            : Map(\FairRefinementTarget.State.value, from: \EscapedStateNamesModel.State.`default`)
        try check(escapedSource, name: "default", formalName: "default", mapping: escaped)
        let renamed = projecting
            ? Map(\FairRefinementTarget.State.value, from: \BoundStateNamesModel.State.Init, projecting: Int.self)
            : Map(\FairRefinementTarget.State.value, from: \BoundStateNamesModel.State.Init)
        try check(renamedSource, name: "Init", formalName: "Init__2", mapping: renamed)
    }

    @Test("state fields keep Swift identity when formal behavior names are occupied")
    func retainsFieldsNamedAfterBehavior() throws {
        let lexicalStems = ["WF_count": "_WF_count", "SF_count": "_SF_count", "_1": "v_1"]
        for name in ["Init", "Next", "Spec", "TRUE", "FALSE", "BOOLEAN", "STRING", "Len", "Cardinality", "Int", "Nat", "PrintT", "RandomSubset",
                     "WF_count", "SF_count", "_1"] {
            let sibling = lexicalStems[name] ?? (name == "Spec" ? "Spec__2" : "count")
            let formalName = lexicalStems[name].map { "\($0)__2" }
                ?? (["PrintT", "RandomSubset"].contains(name) ? name
                    : name == "Spec" ? "Spec__3" : "\(name)__2")
            let source = try parseSpecTestClosure("""
            { scope in
                let \(name) = Var<Int>("\(name)")
                Variable(\(name), 0)
                let \(sibling) = Var<Int>("\(sibling)")
                Variable(\(sibling), 1)
                Do(TestControlLabel.advance) { Assign(\(name), to: \(name) + 1) }
            }
            """)
            let specification = SpecParser.parseSpecClosure(named: "BoundStateNames", source,
                sourceTypes: .init(enums: [parserTestEnum("TestControlLabel", cases: ["advance": .string("advance")])]))
            try #require(specification.diagnostics.isEmpty)
            let compiled = try specification.compile()
            let variable = try #require(compiled.layout.testVariableID(named: name))
            let runtime = CompiledRuntime(compilation: compiled)
            let initial = try #require(try runtime.initialStates().first)
            #expect(try initial.value(for: variable) == .integer(0))
            let next = try #require(try runtime.successors(from: initial).first)
            #expect(try next.state.value(for: variable) == .integer(1))
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
            let api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions)
            #expect(api.variables.first?.argumentLabel == name)
            let token = try #require(TLAStateProjection.Token(validating: formalName))
            let siblingToken = try #require(TLAStateProjection.Token(validating: sibling))
            let projected = try initial.projection(using: compiled.layout)
            #expect(projected.value(for: token) == .int(0))
            #expect(projected.value(for: siblingToken) == .int(1))
            var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "BoundStateNames", program: program))
            let native = try emitter.machineMembers().map(\.description).joined(separator: "\n")
            #expect(native.contains(".init(swiftName: \"\(name)\", formalName: \"\(formalName)\")"))
            let output = try compiled.render().tlaBundle.tla
            #expect(output.contains("VARIABLES \(formalName), \(sibling)\n"))
            let initialAssignment = "  /\\ \(formalName) = " + #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 0>>"#
            #expect(output.split(separator: "\n").contains(Substring(initialAssignment)))
            #expect(output.contains("\(formalName)' ="))
        }
    }

    @Test("renamed formal fields retain their complete initial failure prefix")
    func retainsRenamedFailurePrefix() throws {
        let source = try parseSpecTestClosure("""
        { scope in
            let Spec = Var<Int>("Spec")
            let second = Var<Int>("second")
            let third = Var<Int>("third")
            Variable(Spec, 1)
            Variable(second, Spec + 2)
            Variable(third, second + Int.max)
        }
        """)
        let specification = SpecParser.parseSpecClosure(named: "BoundStateNames", source)
        try #require(specification.diagnostics.isEmpty)
        let compiled = try specification.compile()
        let outcomes = try CompiledRuntime(compilation: compiled).initialOutcomes()
        #expect(outcomes.states.isEmpty)
        #expect(outcomes.failures.count == 1)
        let failure = try #require(outcomes.failures.first)
        #expect(failure.site == .initializer(2))
        let prefix = try failure.formalBindingsBeforeFailure()
        #expect(prefix.entries.count == 2)
        #expect(prefix.value(for: try #require(.init(validating: "Spec__2"))) == .int(1))
        #expect(prefix.value(for: try #require(.init(validating: "second"))) == .int(3))
        #expect(try compiled.render().tlaBundle.tla.contains("[name |-> \"Spec__2\", value |-> "))
    }

    @Test("authored PlusCal uses the same formal state names as direct TLA", arguments: ["Spec", "Len", "Cardinality", "Int", "Nat", "PrintT", "RandomSubset"])
    func retainsFormalNamesInAuthoredExport(name: String) throws {
        let imports = ["PrintT": "Extends(.tlc)", "RandomSubset": "Extends(.randomization)"][name] ?? ""
        let source = try parseSpecTestClosure("""
        {
            \(imports)
            let \(name) = Var<Int>("\(name)")
            Variable(\(name), 0)
            let workers = Algorithm(label: "Workers") {
                Do(TestControlLabel.advance) { Assign(\(name), to: \(name) + 1) }
            }
            workers
        }
        """)
        let specification = SpecParser.parseSpecClosure(named: "BoundStateNames", source,
            sourceTypes: .init(enums: [parserTestEnum("TestControlLabel", cases: ["advance": .string("advance")])]))
        try #require(specification.diagnostics.isEmpty)
        let compiled = try specification.compile()
        let variable = try #require(compiled.layout.testVariableID(named: name))
        let runtime = CompiledRuntime(compilation: compiled)
        let initial = try #require(try runtime.initialStates().first)
        #expect(try initial.value(for: variable) == .integer(0))
        let next = try #require(try runtime.successors(from: initial).first)
        #expect(try next.state.value(for: variable) == .integer(1))
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let module = try program.renderModule()
        let authored = try #require(try program.renderAuthoredPlusCal(declarations: module))
        let formalName = "\(name)__2"
        #expect(module.renderedModuleSource.contains("VARIABLES \(formalName), pc\n"))
        #expect(authored.contains("\(formalName) = 0"))
        #expect(authored.contains("\(formalName) :="))
        #expect(!authored.contains("\(name) :="))
    }

    @Test("a state named vars retains its value without a conflicting generated tuple alias")
    func retainsVarsStateName() throws {
        let source = try parseSpecTestClosure("""
        { scope in
            let vars = Var<Int>("vars")
            Variable(vars, 0)
            let count = Var<Int>("count")
            Variable(count, 1)
        }
        """)
        let specification = SpecParser.parseSpecClosure(named: "BoundStateNames", source)
        try #require(specification.diagnostics.isEmpty)
        let compiled = try specification.compile()
        let runtime = CompiledRuntime(compilation: compiled)
        let initial = try #require(try runtime.initialStates().first)
        let variable = try #require(compiled.layout.testVariableID(named: "vars"))
        #expect(try initial.value(for: variable) == .integer(0))
        let output = try compiled.render().tlaBundle.tla
        #expect(output.contains("VARIABLES vars, count\n"))
        #expect(!output.split(separator: "\n").contains { $0.hasPrefix("vars ==") })
        #expect(output.contains("[][Next]_<<vars, count>>"))
    }

    @Test("escaped Swift declarations retain unescaped model identities")
    func resolvesEscapedStateNames() throws {
        let compiled = try syntaxSpecification(EscapedStateNamesModel.self, in: "StateDeclarationNamesFixtures.swift")
        let names = Set(compiled.layout.variables.map(\.declaration.name))
        #expect(names.isSuperset(of: ["repeat", "default", "case"]))
        #expect(names.allSatisfy { !$0.contains("`") })
        let scenario = try #require(EscapedStateNamesModel.Machine.validationScenarios().first)
        #expect(EscapedStateNamesModel.Machine.formalPropertyNames[.`defer`] == "defer")
        #expect(EscapedStateNamesModel.State.displayNames[\EscapedStateNamesModel.State.`repeat`] == "repeat")
        let initial = try #require(scenario.initialMachines().first)
        #expect(initial.state.`repeat` == "payload")
        #expect(initial.state.`default` == 1)
        let next = try #require(initial.successors().first?.machine)
        #expect(next.state.`repeat` == "visited")
        #expect(next.state.`default` == 2)
    }

    @Test("mutable state-handle bindings fail before lowering")
    func rejectsMutableStateHandle() throws {
        let source = """
        struct MutableHandle {
            struct State { var count: Int }
            enum Action: String, CaseIterable, Sendable { case advance }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
                    var state = State.initially(in: scope, count: .value(0))
                    Do(Action.advance) { state.count.set(state.count + 1) }
                }
            }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "MutableHandle")
            Issue.record("A mutable initial-state binding compiled")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == "Bind the initial state once in the enclosing specification scope.")
        }
    }

    @Test("anonymous scope-based declarations are rejected")
    func rejectsRemovedSharedDeclarationSpelling() throws {
        for source in [
            "{ scope in scope.sharedVar(initial: 0) }",
            "{ let counter = Algorithm(label: \"Counter\", scoped: { scope in scope.sharedVar(initial: 0) }); counter }"
        ] {
            let spec = SpecParser.parseSpecClosure(named: "AnonymousState", try parseSpecTestClosure(source))
            let diagnostic = try #require(spec.diagnostics.first)
            #expect(diagnostic.message.contains("unsupported") || diagnostic.message.contains("State"))
            #expect(diagnostic.sourceSpan.location != .unavailable)
            #expect(throws: SourceParseDiagnostic.self) { try spec.compile() }
        }
    }

    @Test("state labels require one nonempty literal at the declaration")
    func rejectsInvalidStateDisplayLabels() throws {
        for argument in ["1", "\"\"", "\"count \\(1)\"", "\"one\", label: \"two\""] {
            let source = """
            struct InvalidStateLabel {
                struct State { @TLAName(label: \(argument)) var count = 0 }
                static var spec: TLASpec { #spec(State.self) { _ in } }
            }
            """
            do {
                _ = try CompiledModel(source: source, declarationNamed: "InvalidStateLabel")
                Issue.record("An invalid state display label compiled")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.sourceSpan.location != .unavailable)
                #expect(diagnostic.message.contains("display label") || diagnostic.message.contains("attribute"))
            }
        }
    }

    @Test("invalid state labels fail in an external Swift consumer")
    func rejectsInvalidSwiftStateLabels() throws {
        let build = try buildExternalConsumer("InvalidStateDisplayLabel")
        #expect(build.status != 0)
        let diagnostics = build.output.split(separator: "\n").filter {
            $0.contains("Use a nonempty literal display label.")
        }
        #expect(!diagnostics.isEmpty, "Expected a state-label diagnostic: \(build.output)")
        #expect(build.output.contains("InvalidStateDisplayLabel.swift:7:"))
    }

    @Test("scoped state names derive from Swift bindings across builder scopes")
    func derivesStateNames() throws {
        let compiled = try syntaxSpecification(BoundStateNamesModel.self, in: "StateDeclarationNamesFixtures.swift")
        let names = Set(compiled.layout.variables.map(\.declaration.name))
        #expect(names.isSuperset(of: ["text", "Init", "seen"]))
        #expect(!names.contains("payload"))
        let displayNames = Dictionary(uniqueKeysWithValues: compiled.description.variables.map { ($0.name, $0.displayName) })
        #expect(displayNames["text"] == "Current text")
        #expect(displayNames["Init"] == "Current text")
        #expect(displayNames["seen"] == "Visited?")
        #expect(BoundStateNamesModel.State.displayNames[\BoundStateNamesModel.State.text] == "Current text")
        #expect(BoundStateNamesModel.State.displayNames[\BoundStateNamesModel.State.Init] == "Current text")
        #expect(BoundStateNamesModel.State.fieldIdentities[\BoundStateNamesModel.State.Init]?.swiftName == "Init")
        #expect(BoundStateNamesModel.State.fieldIdentities[\BoundStateNamesModel.State.Init]?.formalName == "Init")
        let machines = try BoundStateNamesModel.Machine.initialMachines()
        #expect(machines.count == 2)
        #expect(Set(machines.map(\.state.Init)) == [0, 1])
        for machine in machines {
            #expect(machine.state.text == "payload")
            let token = try #require(TLAStateProjection.Token(validating: "Init__2"))
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .int(machine.state.Init))
            let successors = try machine.successors()
            #expect(successors.count == 1)
            #expect(successors.first?.machine.state.text == "visited")
            #expect(successors.first?.machine.state.Init == machine.state.Init + 1)
        }
    }

    @Test("changing a state display label leaves formal identity unchanged")
    func stateLabelsArePresentationOnly() throws {
        func compile(_ label: String) throws -> CompiledSpecification {
            let source = Parser.parse(source: """
            struct LabelIdentity {
                struct State { @TLAName(label: "\(label)") var count = 0 }
                static var spec: TLASpec { #spec(State.self) { _ in } }
            }
            """)
            let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            return try parsedAuthoredStateSpec(declaration).compile()
        }
        let first = try compile("Count")
        let second = try compile("Number of visits")
        #expect(first.identity == second.identity)
        #expect(try first.render().tlaBundle.tla == second.render().tlaBundle.tla)
        #expect(try !second.render().tlaBundle.tla.contains("Number of visits"))
        #expect(first.description.variables.map(\.name) == second.description.variables.map(\.name))
        #expect(first.description.variables.first?.displayName == "Count")
        #expect(second.description.variables.first?.displayName == "Number of visits")
    }
}
