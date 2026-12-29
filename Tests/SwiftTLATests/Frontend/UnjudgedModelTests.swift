import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion

/// A model the macro cannot read alone is judged by the plugin, which reads the whole module. The macro makes such a
/// model name the plugin's record, so a target without the plugin cannot build it: no model runs or is checked
/// unless some read applied every rule to it, the refusal-before-the-first-write rule among them.
struct UnjudgedModelTests {
    @Test("An external client cannot compile an unchecked scalar or collection holder")
    func missingWholeTargetValidation() throws {
        let result = try buildExternalConsumer("InvalidUncheckedHolders")
        try #require(result.status != 0)
        for owner in ["UnrecordedHolder", "UnrecordedCopiesHolder"] {
            #expect(result.output.contains(owner), "\(result.output)")
        }
        #expect(result.output.contains("The macro cannot judge this model alone"), "\(result.output)")
        #expect(result.output.contains("SwiftTLAGate"), "\(result.output)")
    }

    private static func members(_ source: String, module: String = "Fixtures") throws -> String {
        let tree = Parser.parse(source: source)
        let declaration = try #require(tree.statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext(sourceFiles: [tree: .init(moduleName: module, fullFilePath: "M.swift")])
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(context.diagnostics.isEmpty)
        return members.map(\.description).joined(separator: "\n")
    }

    @Test("A model that reads another file's helper after a write needs the plugin to build")
    func unjudgedNeedsThePlugin() throws {
        // `Bell` is declared in another file, so the macro cannot tell whether `ring` says no after this step writes.
        // Only the whole-module read can say so.
        let members = try Self.members("""
            @TLAModel struct Gatekeeper {
                @Owned private(set) var bell = Bell()
                private(set) var value = 0
                @Action mutating func admit() throws {
                    value = 1
                    try bell.ring()
                }
            }
            """)
        #expect(members.contains("SwiftTLAGateRecord()._swiftTLAFacts_"))
        #expect(!members.contains("SwiftTLAGateRecord.Facts?"))
    }

    /// Whether the macro alone lets the model build: it says nothing, and does not ask for the plugin's record.
    private static func buildsWithMacroAlone(_ source: String) throws -> Bool {
        let tree = Parser.parse(source: source)
        let declaration = try #require(tree.statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext(sourceFiles: [tree: .init(moduleName: "Fixtures", fullFilePath: "M.swift")])
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        let errors = context.diagnostics.filter { $0.diagMessage.severity == .error }
        return errors.isEmpty && members.map(\.description).joined().contains("SwiftTLAGateRecord.Facts?")
    }

    /// From the PR 689 review: asserts SwiftTLA does not read as assertions. Neither may build on the macro alone.
    @Test("An assert in a closure or a nested type does not build on the macro alone", arguments: [
        """
        @TLAModel struct AssertInClosure {
            private(set) var xs: [Int] = []
            @Process private static func run() async throws { while true { try await go() } }
            @Step private mutating func go() throws {
                try #when(xs.count < 3)
                assert(xs.count < 10)
                xs = xs.map { v in assert(v < 1); return v + 1 } + [0]
            }
        }
        """,
        """
        @TLAModel struct AssertInNestedType {
            struct Box { static func f(_ value: Int) -> Int { assert(value < 2); return value } }
            private(set) var n = 0
            @Action mutating func step() throws {
                try #when(n < 3)
                n = Box.f(n) + 1
            }
        }
        """
    ])
    func hiddenAssertsNeedAJudgingRead(source: String) throws {
        #expect(try !Self.buildsWithMacroAlone(source))
    }

    @Test("A model the macro judged alone builds without the plugin")
    func judgedBuildsAlone() throws {
        let members = try Self.members("""
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func advance() throws {
                    try #when(value == 0)
                    value = 1
                }
            }
            """)
        #expect(members.contains("SwiftTLAGateRecord.Facts?"))
    }

    @Test("A module name alone cannot authorize an unresolved holder")
    func moduleNameIsNotAuthority() throws {
        let members = try Self.members("""
            @TLAModel struct Gatekeeper {
                @Owned private(set) var bell = Bell()
                private(set) var value = 0
                @Action mutating func admit() throws {
                    try bell.ring()
                    value = 1
                }
            }
            """, module: "SwiftTLA")
        #expect(!members.contains("SwiftTLAGateRecord.Facts?"))
        #expect(members.contains("SwiftTLAGateRecord()._swiftTLAFacts_"))
    }
}
