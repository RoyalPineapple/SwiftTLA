import Foundation
import SwiftParser
import SwiftSyntax
import enum SwiftTLAGateCore.Gate
@testable import UpstreamParity
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The expected text in this suite is written by hand from the models declared here.
struct AuthoredDefinitionNameExportTests {
    private let source = """
        @TLAModel struct NamedCalls {
            private(set) var count = 0
            @TLAName("AtLeastOne") private func atLeastOne(_ input: Int) -> Int { input < 1 ? 1 : input }
            @Action mutating func advance() { count = atLeastOne(count) }
        }
        """

    @Test("a module's own definition with one resolved instance is exported under the author's name")
    func exportsAuthoredDefinitionName() throws {
        let parameter = "input"
        let turn = try CheckedTurn(source: source, declaration: "NamedCalls")
        let helper = try #require(turn.checked.helpers.first)
        #expect(turn.checked.helpers.count == 1)
        #expect(helper.name.swift == "atLeastOne")
        #expect(helper.name.tla == "AtLeastOne")
        #expect(helper.parameters.map(\.name.swift) == [parameter])
        #expect(turn.bundle.tla.contains("AtLeastOne(\(parameter)) == IF \(parameter) < 1 THEN 1 ELSE \(parameter)"))
        #expect(try turn.definition("advance") == "count' = AtLeastOne(count)")
        #expect(!turn.bundle.tla.contains("__NamedCalls_resolvedFunction"))
    }

    @Test("The Swift helper and the exported operator share the name allocated beside a property")
    func resolvesAHelperBesideAProperty() throws {
        let file = Parser.parse(source: """
            import SwiftTLA
            @TLAModel struct Same {
                private(set) var count = 0
                private func count(_ input: Int) -> Int { input + 1 }
                @Action mutating func add() { count = self.count(count) }
            }
            """)
        let declaration = try #require(file.statements.last?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        let model = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked).authored
        let helper = try #require(try model.namedHelpers().helpers.first)
        #expect(checked.model?.helpers.first?.name.tla == "count_function")
        #expect(try model.helperName(helper.declaration) == "count_function")
    }

    @Test("naming a definition leaves the checked names of the export unchanged")
    func keepsCheckedNames() throws {
        let result = Gate.check(source: source, file: "NamedCalls.swift")
        let model = try CheckedGraphSpecification(result: result, declaration: "NamedCalls")
        #expect(model.actions == [RenderedAction(sourceName: "advance", arguments: [], renderedName: "advance")])
        #expect(model.checkNames.isEmpty)
        #expect(model.invariantNames.isEmpty)
        #expect(model.reachabilityNames.isEmpty)
        #expect(model.temporalNames.isEmpty)
        #expect(model.refinementNames.isEmpty)
        #expect(model.tlaBundle.tla.contains("VARIABLE count\n"))
    }

    @Test("A generated name beside an authored name keeps its recursive state and guard captures")
    func mixesAuthoredAndGeneratedNames() throws {
        let mixed = """
            @TLAModel struct Mixed {
                private(set) var count = 0
                private(set) var limit = 3
                @TLAName("Total") private func total(_ n: Int) -> Int { running(n) }
                private func running(_ n: Int) -> Int {
                    if n == 0 || count >= limit { 0 } else { count + running(n - 1) }
                }
                @TLAName("running") @Action mutating func update() { count = total(2) }
                @Action mutating func direct() { count = running(2) }
            }
            """
        let turn = try CheckedTurn(source: mixed, declaration: "Mixed")
        #expect(turn.bundle.tla.contains("RECURSIVE running_(_, _, _)"))
        #expect(try turn.definition("Total") == "running_(n, count, limit)")
        #expect(try turn.definition("Total_defined") == "running__defined(n, count, limit)")
        let recursive = try turn.definition("running_")
        #expect(recursive.contains("current_count >= current_limit2"))
        #expect(recursive.contains("current_count + (IF n > 0 THEN running_(n - 1, current_count, current_limit2)"))
        #expect(try turn.definition("running").contains("count' = Total(2)"))
        #expect(try turn.definition("direct").contains("count' = running_(2, count, limit)"))

        // A mutually recursive pair with no progress was expressible in the old
        // raw IR. The gate must refuse that cycle before generating either name.
        let cycle = mixed.replacingOccurrences(of: "running(n - 1)", with: "total(n)")
        let rejected = Gate.check(source: cycle, file: "Mixed.swift")
        #expect(rejected.models.isEmpty)
        #expect(rejected.diagnostics.contains { $0.message.contains("calls itself") })
    }
}
