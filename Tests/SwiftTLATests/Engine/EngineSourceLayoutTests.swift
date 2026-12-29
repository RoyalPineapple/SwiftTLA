import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion

/// What swifttla-generate accepts beside the engine models.
@Suite("swifttla-generate expands a file of shared types and libraries")
struct EngineSourceLayoutTests {
    @Test("An engine generation uses the new fields of an existing shared type")
    func changedSharedType() throws {
        let shared = Parser.parse(source: """
            @TLAShared
            struct Trace: Hashable, Sendable {
                let count: Int
            }
            """)
        let model = Parser.parse(source: """
            @TLAModel
            struct Changed {
                private(set) var value: Trace = Trace(count: 0)
                @Action mutating func clear() { value = Trace(count: 0) }
            }
            """)
        let context = BasicMacroExpansionContext()
        let generated = try MacroExpansionHost.expandEngineSource(model, target: [shared, model], in: context)
        #expect(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        #expect(generated.contains("Trace(count: 0)"))
    }

    @Test("An omitted engine helper stays absent even in a tool built with it")
    func removedLibrary() throws {
        let client = """
            @TLAModel
            struct NeedsGraph {
                private(set) var graph = NumberedGraph(count: 1, offsets: [0, 1], targets: [1])
                private(set) var ready = false
                @Action mutating func test() {
                    ready = EngineGraphs.firstEdge(of: 1, in: graph) == 1
                }
            }
            """
        let model = Parser.parse(source: client)
        let schema = Parser.parse(source: """
            @TLAShared
            struct NumberedGraph: Hashable, Sendable {
                let count: Int
                let offsets: [Int]
                let targets: [Int]
            }
            """)
        let helper = Parser.parse(source: """
            @TLALibrary
            enum EngineGraphs {
                static func firstEdge(of node: Int, in graph: NumberedGraph) -> Int {
                    graph.offsets[node - 1] + 1
                }
            }
            """)
        let current = BasicMacroExpansionContext()
        _ = try MacroExpansionHost.expandEngineSource(model, target: [model, schema, helper], in: current)
        try #require(current.diagnostics.isEmpty, "\(current.diagnostics)")
        let replacement = Parser.parse(source: """
            @TLALibrary
            enum EngineGraphs {
                static func other(_ n: Int) -> Int { n }
            }
            """)
        for target in [[model], [model, schema], [model, schema, replacement]] {
            let context = BasicMacroExpansionContext()
            let output = try? MacroExpansionHost.expandEngineSource(model, target: target, in: context)
            #expect(output == nil || !context.diagnostics.isEmpty)
        }
        // The next target must resolve against its own declarations.
        let restored = BasicMacroExpansionContext()
        _ = try MacroExpansionHost.expandEngineSource(model, target: [schema, helper, model], in: restored)
        #expect(restored.diagnostics.isEmpty)
    }

    @Test("The engine target reads each peer once and lists helpers in deterministic order")
    func targetGeneration() throws {
        let sources = [
            "AAConsumer.swift": """
                @TLAModel
                struct Indicator {
                    private(set) var sample: Sample = Sample(count: 0)
                    @Action mutating func clear() { sample = Sample(count: 0) }
                    @Invariant var ready: Bool { Samples.isClear(sample) }
                }
                """,
            "Data.swift": """
                @TLAShared
                struct Sample: Hashable, Sendable {
                    let count: Int
                }
                """,
            "Operations.swift": """
                @TLALibrary
                enum Samples {
                    static func isClear(_ sample: Sample) -> Bool { sample.count == 0 }
                }
                """
        ]
        let names = sources.keys.sorted()
        var parsed: [String] = []
        let round = try MacroExpansionHost.EngineTarget(names: Array(names.reversed())) { name in
            parsed.append(name)
            return try MacroExpansionHost.parseEngineSource(try #require(sources[name]))
        }
        let outputs = try round.expand()
        #expect(parsed == names)
        #expect(outputs.map(\.name) == ["Data.swift", "Operations.swift", "AAConsumer.swift"])
        let model = try #require(outputs.last)
        #expect(model.source.contains("case .`clear`: return true"))
        // A single input uses the same census, even for declarations in a later file.
        let next = try MacroExpansionHost.EngineTarget(names: names) { name in
            try MacroExpansionHost.parseEngineSource(try #require(sources[name]))
        }
        let single = try next.expand(only: model.name)
        #expect(single.map(\.source) == [model.source])
        #expect(parsed == names)
    }

    @Test("An engine child precedes its owner even when the owner is declared first")
    func ownedDependencyOrder() throws {
        let parent = """
            @TLAModel struct Parent {
                @Owned private(set) var child = Child()
                @Action mutating func begin() throws { try child.begin() }
            }
            """
        let child = """
            @TLAModel struct Child {
                private(set) var entered = false
                @Action mutating func begin() throws {
                    try #when(!entered)
                    entered = true
                }
            }
            """
        func compile(_ second: String?, only: String? = nil) throws -> [String] {
            let names = second == nil ? ["A.swift"] : ["A.swift", "B.swift"]
            let target = try MacroExpansionHost.EngineTarget(names: names) { name in
                try MacroExpansionHost.parseEngineSource(name == "A.swift" ? parent : #require(second))
            }
            return try target.expand(only: only).map(\.name)
        }
        #expect(try compile(child) == ["B.swift", "A.swift"])
        #expect(try compile(child, only: "A.swift") == ["A.swift"])
        let cycle = """
            @TLAModel struct Child {
                @Owned private(set) var parent = Parent()
                @Action mutating func begin() throws { try parent.begin() }
            }
            """
        let conflict = "@TLAShared struct Parent: Hashable, Sendable { let id: Int }"
        for selection: String? in [nil, "A.swift"] {
            for (source, reason) in [(cycle, "Parent → Child → Parent"), (conflict, "Multiple engine declarations named Parent"),
                                     (nil, "Missing held engine model: Child")] {
                do {
                    _ = try compile(source, only: selection)
                    Issue.record("Expected failure for \(reason)")
                } catch {
                    #expect(String(describing: error).contains(reason))
                }
            }
        }
    }

    @Test("A generic engine owner depends on the declared box and receives the model from its client")
    func genericRoleDependencies() throws {
        let owner = """
            @TLAModel public struct Owner<M: Model> {
                @Owned public private(set) var item: M
                @Owned public private(set) var request: Box<M.Input>
                @Action public mutating func accept(_ next: M.Input) { request.replace(next) }
            }
            """
        let box = """
            @TLAModel public struct Box<Value: Sendable> {
                public private(set) var value: Value
                @Action public mutating func replace(_ next: Value) { value = next }
            }
            """
        func compile(_ source: String, includingBox: Bool) throws -> [String] {
            let peers = includingBox ? ["A.swift", "B.swift"] : ["A.swift"]
            let target = try MacroExpansionHost.EngineTarget(names: peers) { name in
                try MacroExpansionHost.parseEngineSource(name == "A.swift" ? source : box)
            }
            return try target.expand().map(\.name)
        }
        #expect(try compile(owner, includingBox: true) == ["B.swift", "A.swift"])
        #expect {
            _ = try compile(owner, includingBox: false)
        } throws: { error in
            String(describing: error).contains("Missing held engine model: Box")
        }
    }

    @Test("Target conflicts fail before expanding any model")
    func duplicateEngineInputs() {
        #expect {
            _ = try MacroExpansionHost.EngineTarget(names: ["B.swift", "A.swift"]) { _ in
                try MacroExpansionHost.parseEngineSource("@TLAShared struct Duplicate: Hashable, Sendable { let id: Int }")
            }
        } throws: { error in
            String(describing: error).contains("Multiple engine declarations named Duplicate")
        }
        #expect {
            _ = try MacroExpansionHost.EngineTarget(names: ["A.swift", "A.swift"]) { _ in
                try MacroExpansionHost.parseEngineSource("@TLAShared struct Part: Hashable, Sendable { let id: Int }")
            }
        } throws: { error in
            String(describing: error).contains("Multiple engine declarations named A.swift")
        }
    }

    @Test("The engine identity follows reached helper bodies and a reached cycle blocks publication")
    func cyclicLibraries() throws {
        let sources = [
            "Client.swift": """
                @TLAModel
                struct Counter {
                    private(set) var count = 0
                    @Action mutating func increment() { count += 1 }
                    @Invariant var legal: Bool { First.accepts(count) }
                }
                """,
            "First.swift": "@TLALibrary enum First { static func accepts(_ value: Int) -> Bool { Last.accepts(value) } }",
            "Last.swift": "@TLALibrary enum Last { static func accepts(_ value: Int) -> Bool { First.accepts(value) } }"
        ]
        func compile(_ last: String) throws -> String {
            let round = try MacroExpansionHost.EngineTarget(names: Array(sources.keys)) { name in
                let source = try #require(sources[name])
                return try MacroExpansionHost.parseEngineSource(name == "Last.swift" ? last : source)
            }
            let generated = try round.expand()
            #expect(generated.map(\.name) == ["First.swift", "Last.swift", "Client.swift"])
            let client = try #require(generated.first { $0.name == "Client.swift" })
            let declarations = Parser.parse(source: client.source).statements
            let counter = try #require(declarations.compactMap { $0.item.as(StructDeclSyntax.self) }
                .first { $0.name.text == "Counter" })
            return try generatedSwiftDigest(in: counter.memberBlock.members.map(\.decl))
        }

        // Counter calls First, which calls Last. Keep both callers byte-identical.
        // Editing another function in Last must leave Counter's identity alone.
        func terminal(_ threshold: Int, unused: Int) -> String {
            """
            @TLALibrary
            enum Last {
                static func accepts(_ value: Int) -> Bool { value >= \(threshold) }
                static func unused(_ value: Int) -> Bool { value >= \(unused) }
            }
            """
        }
        let accepted = try compile(terminal(0, unused: 0))
        let rejected = try compile(terminal(1, unused: 0))
        let sibling = try compile(terminal(0, unused: 1))
        #expect(accepted != rejected)
        #expect(accepted == sibling)

        let cycle = try #require(sources["Last.swift"])
        #expect { _ = try compile(cycle) } throws: { error in
            let diagnostic = String(describing: error)
            return diagnostic.contains("First.accepts") && diagnostic.contains("calls itself")
        }
    }

    private static func expand(_ source: String) throws -> String {
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineSource(Parser.parse(source: source), in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return expanded
    }

    @Test("An engine struct expands its generated state, configuration and payload action")
    func structModel() throws {
        let expanded = try Self.expand("""
            @TLAModel
            struct EngineCounter {
                enum Phase: String, CaseIterable, Sendable { case ready }
                let bound: Int
                private(set) var count = 0
                private(set) var phase: Phase = .ready

                @TLAName("Advance") @Action mutating func advance(@In(1...2) delta: Int) throws {
                    try #when(count < bound)
                    count += delta
                }
            }

            extension State {}
            """)
        for marker in ["@TLAModel", "@Action", "@_TLA", "@TLAName"] {
            #expect(!expanded.contains(marker))
        }
        for declaration in ["struct Configuration", "case advance(delta: Int)"] {
            #expect(expanded.contains(declaration))
        }
        let file = Parser.parse(source: expanded)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "EngineCounter" })
        let fields = model.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
        #expect(fields.contains { $0.bindings.first?.pattern.trimmedDescription == "fieldIdentities" })
        let extensions = file.statements.compactMap { $0.item.as(ExtensionDeclSyntax.self) }
        func targets(conformingTo name: String) -> [String] {
            extensions.filter { declaration in
                declaration.inheritanceClause?.inheritedTypes.contains { $0.type.trimmedDescription == name } == true
            }.map { $0.extendedType.trimmedDescription }
        }
        #expect(targets(conformingTo: "SwiftTLA.GeneratedModelFields") == ["EngineCounter"])
        #expect(targets(conformingTo: "SwiftTLA.GeneratedModelConfiguration") == ["EngineCounter.Configuration"])
        #expect(targets(conformingTo: "SwiftTLA.FiniteTLAValueDomain") == ["EngineCounter.Phase"])
        #expect(extensions.filter { $0.extendedType.trimmedDescription == "State" }.count == 1)
    }

    @Test("An engine model carries its @Outputs enum inside it")
    func modelWithEffects() throws {
        let expanded = try Self.expand("""
            @TLAModel
            struct Pinger {
                @Outputs
                enum Output { case ping }

                private(set) var sent = 0
                @Action mutating func go() throws {
                    try #when(sent < 2)
                    sent += 1
                    outputs.ping()
                }
            }

            """)
        #expect(!expanded.contains("@Outputs"))
        #expect(expanded.contains("struct OutputRequests"))
        #expect(expanded.contains("func _liveOutput("))
    }

    @Test("An engine model's @Outputs enum beside the model is not a layout swifttla-generate accepts")
    func outputsBesideTheModel() {
        #expect {
            _ = try MacroExpansionHost.expandEngineSource(Parser.parse(source: """
                @TLAModel
                struct Pinger {
                    private(set) var sent = 0
                    @Action mutating func go() { sent += 1 }
                }

                @Outputs
                enum PingerOut { case ping }
                """), in: BasicMacroExpansionContext())
        } throws: { error in
            String(describing: error).contains("one top-level @TLAModel")
        }
    }

    private static func expandOwner(_ owner: String, with members: [String: String]) throws -> String {
        var sources = members
        sources["Owner.swift"] = owner
        let target = try MacroExpansionHost.EngineTarget(names: Array(sources.keys)) { name in
            try MacroExpansionHost.parseEngineSource(try #require(sources[name]))
        }
        let outputs = try target.expand(only: "Owner.swift")
        return try #require(outputs.first).source
    }

    @Test("An engine model with @Owned members and an @Outputs method expands to its system machine")
    func modelWithMembers() throws {
        let expanded = try Self.expandOwner("""
            @TLAModel
            struct PingPair {
                @Owned private(set) var pinger = Pinger()
                @Owned private(set) var ponger = Ponger()

                @Action mutating func go() throws {
                    try pinger.go()
                }

                @Outputs(of: \\Self.pinger)
                private mutating func pingerSaid(_ output: Pinger.Output) {
                    switch output {
                    case .ping: ponger.hear()
                    }
                }
            }
            """, with: [
                "Pinger.swift": """
                    @TLAModel struct Pinger {
                        @Outputs enum Output { case ping }
                        private(set) var sent = 0
                        @Action mutating func go() throws {
                            try #when(sent < 2)
                            sent += 1
                            outputs.ping()
                        }
                    }
                    """,
                "Ponger.swift": """
                    @TLAModel struct Ponger {
                        private(set) var received = 0
                        @Action mutating func hear() { received += 1 }
                    }
                    """
            ])
        for marker in ["@TLAModel", "@Owned", "@Outputs"] {
            #expect(!expanded.contains(marker))
        }
        #expect(expanded.contains("typealias Interleaving = SwiftTLA.SystemMachine<_SwiftTLASystem>"))
        let file = Parser.parse(source: expanded)
        try #require(!file.hasError)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "PingPair" })
        try Self.expectMember("pinger", type: "Pinger", in: model)
        try Self.expectMember("ponger", type: "Ponger", in: model)
    }

    /// The authored constructor supplies a missing member only. A selected
    /// start must fill the same slot without constructing another value.
    private static func expectMember(_ role: String, type: String, in model: StructDeclSyntax, linked: Bool = false) throws {
        let fields = model.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
        let member = try #require(fields.first { $0.pattern.trimmedDescription == role })
        #expect(member.typeAnnotation?.type.trimmedDescription == type)
        let storage = linked ? "SwiftTLA.LinkedDoor<\(type)>" : type
        let slot = try #require(fields.first { $0.pattern.trimmedDescription == "_" + role })
        #expect(slot.typeAnnotation?.type.trimmedDescription == storage)
        #expect(slot.initializer == nil)
        let start = try #require(fields.first { $0.pattern.trimmedDescription == "_swiftTLAStart_" + role })
        #expect(start.typeAnnotation?.type.trimmedDescription == storage)
        guard case .getter(let body)? = start.accessorBlock?.accessors, body.count == 1,
              case .expr(let expression)? = body.first?.item else {
            Issue.record("Expected a single start value for \(role)")
            return
        }
        let choice = "SwiftTLA._initialOwnedMembers(for: Self.self, as: _SwiftTLAInitialMembers.self)?._\(role) ?? \(type)()"
        let expected = linked ? ".init(\(choice), role: \(String(reflecting: role)))" : choice
        #expect(expression.trimmedDescription == expected)
    }

    @Test("An inferred linked property retains its authored type and constructor when expanded")
    func linkedConstructor() throws {
        let expanded = try Self.expandOwner("""
            @TLAModel
            struct Store {
                @Linked(capacity: 2) var inventory = Inventory()
                @Action mutating func place() throws { try $inventory.send(.reserve) }
            }
            """, with: [
                "Inventory.swift": """
                    @TLAModel struct Inventory {
                        private(set) var reserved = false
                        @Action mutating func reserve() { reserved = true }
                    }
                    """
            ])
        let file = Parser.parse(source: expanded)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        try Self.expectMember("inventory", type: "Inventory", in: model, linked: true)
        #expect(!file.hasError)
    }

    @Test("a shared type and a library in one file expand to plain Swift")
    func sharedDeclarations() throws {
        let expanded = try Self.expand("""
            import SwiftTLA
            import SwiftTLADeclarations

            @TLAShared
            package struct Span: Hashable, Sendable {
                package let length: Int
            }

            @TLALibrary
            package enum Spans {
                package static func doubled(_ length: Int) -> Int { length + length }
            }
            """)
        #expect(!expanded.contains("@TLA"))
        #expect(expanded.contains("extension Span: SwiftTLA._GeneratedRecordValue"))
        let file = Parser.parse(source: expanded)
        let spans = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.first { $0.name.text == "Spans" })
        try #require(spans.memberBlock.members.count == 1)
        let helper = try #require(spans.memberBlock.members.first?.decl.as(FunctionDeclSyntax.self))
        #expect(helper.name.text == "doubled")
        #expect(helper.body?.statements.trimmedDescription == "length + length")
        #expect(!expanded.contains("TLALinked"))
    }

    @Test("a file that mixes a library with another declaration is refused", arguments: [
        "@TLALibrary enum Operators {}\n@TLAModel enum Model {}",
        "@TLALibrary enum Operators {}\nstruct Plain {}"
    ])
    func mixedFile(source: String) {
        #expect { try Self.expand(source) } throws: { error in
            String(describing: error).contains("one top-level @TLAModel")
        }
    }
}
