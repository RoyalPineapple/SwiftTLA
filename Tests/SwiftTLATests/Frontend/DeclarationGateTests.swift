import SwiftParser
import SwiftSyntax
import SwiftTLAExport
import Testing
import enum SwiftTLAGateCore.Gate

struct DeclarationGateTests {
    private func read(_ source: String) throws -> Gate.DeclarationResult {
        let file = Parser.parse(source: source)
        let model = try #require(file.statements.last?.item.as(StructDeclSyntax.self))
        return Gate.check(declaration: model)
    }

    @Test func declarationAndModuleFoldOperatorsTheSameWay() throws {
        let source = """
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func jump() { count = count + 2 * 3 }
            }
            """
        let declaration = try read(source)
        let model = try #require(declaration.model)
        let module = try #require(Gate.check(source: source, file: "Counter").models.first)
        #expect(try model.exported() == module.exported())
    }

    @Test func aSiblingIsResolvedByTheModuleAtTheOriginalLocation() throws {
        let source = """
            // cafés 🚲
            enum Color: String, CaseIterable { case red, blue }
            @TLAModel struct Signal {
                private(set) var color: Color = .red
                @Action mutating func go() { color = .blue }
            }
            """
        let result = try read(source)
        #expect(result.model == nil)
        #expect(result.diagnostics.isEmpty)
        let first = try #require(result.unresolved.first)
        #expect(first.node.trimmedDescription == "Color")
        #expect(first.position.utf8Offset == source.utf8.count - "Color = .red\n    @Action mutating func go() { color = .blue }\n}".utf8.count)
        #expect(Gate.check(source: source, file: "Signal.swift").models.count == 1)
    }

    @Test func authoringFixUsesTheOriginalToken() throws {
        let result = try read("""
            // Another declaration precedes the model
            struct Other {}
            @TLAModel struct Mutable { var value = 0 }
            """)
        let first = try #require(result.diagnostics.first)
        #expect(result.unresolved.isEmpty)
        #expect(first.node.trimmedDescription == "value")
        #expect(!first.fixIts.isEmpty)
    }
}

extension DeclarationGateTests {
    @Test func anOldSpellingGetsTheSameMessageInBothHosts() throws {
        let source = """
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func reset() throws { try require(value > 0); value = 0 }
            }
            """
        let declaration = try read(source)
        let module = Gate.check(source: source, file: "Counter.swift")
        #expect(declaration.diagnostics.map(\.message) == ["`require` is now `#when`: write `try #when(condition)`."])
        #expect(declaration.diagnostics.map(\.message) == module.diagnostics.map(\.message))
    }
}
