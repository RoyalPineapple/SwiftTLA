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
        // No census means a standalone client of the installed engine.
        _ = try Self.expand(client)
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
        // Unwinding a failed expansion restores standalone linkage.
        _ = try Self.expand(client)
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
        for declaration in ["struct State", "struct Machine", "struct Configuration", "case advance(delta: Int)"] {
            #expect(expanded.contains(declaration))
        }
        let extensions = Parser.parse(source: expanded).statements.compactMap { $0.item.as(ExtensionDeclSyntax.self) }
        func targets(conformingTo name: String) -> [String] {
            extensions.filter { declaration in
                declaration.inheritanceClause?.inheritedTypes.contains { $0.type.trimmedDescription == name } == true
            }.map { $0.extendedType.trimmedDescription }
        }
        #expect(targets(conformingTo: "SwiftTLA._AuthoredModelState") == ["EngineCounter.State"])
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
        #expect(expanded.contains("struct Machine"))
    }

    @Test("An engine model's @Outputs enum beside the model is not a layout swifttla-generate accepts")
    func outputsBesideTheModel() {
        #expect(throws: (any Error).self) {
            _ = try MacroExpansionHost.expandEngineSource(Parser.parse(source: """
                @TLAModel
                struct Pinger {
                    private(set) var sent = 0
                    @Action mutating func go() { sent += 1 }
                }

                @Outputs
                enum PingerOut { case ping }
                """), in: BasicMacroExpansionContext())
        }
    }

    @Test("An engine model with @Owned members and an @Outputs method expands to its system machine")
    func modelWithMembers() throws {
        let expanded = try Self.expand("""
            @TLAModel
            struct PingPair {
                @Owned private(set) var pinger = Pinger()
                @Owned private(set) var ponger = Ponger()

                @Action mutating func go() throws {
                    try pinger.go()
                }

                @Outputs(of: \\Self.pinger)
                private mutating func pingerSaid(_ output: Pinger.Output) throws {
                    switch output {
                    case .ping: try ponger.hear()
                    }
                }
            }
            """)
        for marker in ["@TLAModel", "@Owned", "@Outputs"] {
            #expect(!expanded.contains(marker))
        }
        #expect(expanded.contains("typealias Interleaving = SwiftTLA.SystemMachine<_SwiftTLASystem>"))
        #expect(expanded.contains("var pinger: Pinger = Pinger()"))
        #expect(expanded.contains("var ponger: Ponger = Ponger()"))
    }

    @Test("An inferred linked property retains its authored type and constructor when expanded")
    func linkedConstructor() throws {
        let expanded = try Self.expand("""
            @TLAModel
            struct Store {
                @Linked(capacity: 2) var inventory = Inventory()
                @Owned private(set) var checkout = Checkout(inventory: \\Self.$inventory)
            }
            """)
        let file = Parser.parse(source: expanded)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let fields = model.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self)?.bindings.first }
        let inventory = try #require(fields.first { $0.pattern.trimmedDescription == "inventory" })
        #expect(inventory.typeAnnotation?.type.trimmedDescription == "Inventory")
        #expect(inventory.initializer?.value.as(FunctionCallExprSyntax.self)?.calledExpression.trimmedDescription == "Inventory")
        #expect(!file.hasError)
    }

    @Test("a shared type and a library in one file become plain Swift that a plugin can link")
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
        #expect(expanded.contains("extension Span: SwiftTLA.TLALinked"))
        #expect(expanded.contains("extension Spans: SwiftTLA.TLALinked"))
    }

    @Test("a file that mixes a library with another declaration is refused", arguments: [
        "@TLALibrary enum Operators {}\n@TLAModel enum Model {}",
        "@TLALibrary enum Operators {}\nstruct Plain {}"
    ])
    func mixedFile(source: String) {
        #expect(throws: (any Error).self) { try Self.expand(source) }
    }
}
