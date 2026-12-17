import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompiler
import Testing

struct GeneratedModelLinkIdentityTests {
    private static func target(named formalName: String, writing value: Int) -> String {
        """
        @TLAModel(named: "\(formalName)")
        struct Abstract {
            var value: Int = 0

            @Action("advance") mutating func advance() throws {
                try require(value == 0)
                value = \(value)
            }
        }
        """
    }

    @Test("the generated refinement uses its authored owner even when another model has the same Swift leaf name",
          arguments: ["Abstract", "Right.Abstract"])
    func nestedTargetKeepsItsOwner(_ targetType: String) throws {
        let file = Parser.parse(source: """
            import SwiftTLA
            import SwiftTLAMacros

            enum Right {
                \(Self.target(named: "ExpectedFormalName", writing: 1))

                @TLAModel
                struct Concrete {
                    var value: Int = 0

                    @Action("advance") mutating func advance() throws {
                        try require(value == 0)
                        value = 1
                    }

                    @Refinement("Safety") var abstract: \(targetType).State { .init(value: value) }
                }
            }

            enum Wrong {
                \(Self.target(named: "WrongFormalName", writing: 7))
            }
            """)
        func model(in ownerName: String, named modelName: String) throws -> CompiledModel {
            let owner = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
                .first { $0.name.text == ownerName })
            let declaration = try #require(owner.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
                .first { $0.name.text == modelName })
            return try CompiledModel(fixtureDeclaration: declaration)
        }

        let concrete = try model(in: "Right", named: "Concrete")
        let intended = try model(in: "Right", named: "Abstract")
        let wrong = try model(in: "Wrong", named: "Abstract")
        let original = try concrete.render(linking: [intended]).tlaBundle
        // A struct refinement names its own instance; the linked module is what identifies the owner.
        #expect(original.tla.contains(" == INSTANCE ExpectedFormalName"))

        do {
            let replaced = try concrete.render(linking: [wrong]).tlaBundle
            Issue.record("Linked the wrong owner: \(replaced.imports.map(\.name))")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "refinements.Safety")
            #expect(diagnostic.expected == "Right.Abstract.Machine")
            #expect(diagnostic.actual == "Wrong.Abstract.Machine")
        }
        #expect(try concrete.render(linking: [wrong, intended]).tlaBundle == original)
    }

    @Test("a nested validation can render from its unchanged declaration slice")
    func typedValidationAcceptsDeclarationSlice() throws {
        let url = testSourceFile("GeneratedModelLinkIdentityFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        let owner = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "ValidationSliceFixture" })
        let declaration = try #require(owner.memberBlock.members.first?.decl.as(StructDeclSyntax.self))
        let scenario = try #require(try ValidationSliceFixture.Counter.scenarios().first)
        let whole = try CompiledModel(fixtureDeclaration: declaration)
        let slice = try CompiledModel(fixtureSource: declaration.trimmedDescription, declarationNamed: "Counter")
        let alteredText = declaration.trimmedDescription.replacingOccurrences(of: "value = 1", with: "value = 7")
        try #require(alteredText != declaration.trimmedDescription)
        let altered = try CompiledModel(fixtureSource: alteredText, declarationNamed: "Counter")

        #expect(whole.program.identity.value == scenario.compilationIdentity)
        #expect(slice.program.identity.value == scenario.compilationIdentity)
        #expect(altered.program.identity.value != scenario.compilationIdentity)
        let baseline = try whole.render(validation: scenario).tlaBundle
        do {
            _ = try altered.render(validation: scenario)
            Issue.record("The scenario accepted a declaration slice with a different action body")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == scenario.name)
        }
        #expect(try slice.render(validation: scenario).tlaBundle == baseline)
    }

    @Test("a typed validation rejects the same declaration under a different enclosing owner")
    func typedValidationRejectsDifferentEnclosingOwner() throws {
        let url = testSourceFile("GeneratedModelLinkIdentityFixtures.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let relocated = source.replacingOccurrences(of: "enum ValidationSliceFixture {", with: "enum DifferentValidationOwner {")
        let file = Parser.parse(source: relocated)
        let owner = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "DifferentValidationOwner" })
        let declaration = try #require(owner.memberBlock.members.first?.decl.as(StructDeclSyntax.self))
        let scenario = try #require(try ValidationSliceFixture.Counter.scenarios().first)
        let candidate = try CompiledModel(fixtureDeclaration: declaration)

        try #require(candidate.program.identity.value == scenario.compilationIdentity)
        do {
            _ = try candidate.render(validation: scenario)
            Issue.record("The scenario accepted an intact declaration owned by a different enclosing type")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == scenario.name)
        }
    }

    @Test("typed validation compares the complete enclosing path when owners share a suffix")
    func typedValidationRejectsOverlappingEnclosingOwners() throws {
        let url = testSourceFile("GeneratedModelLinkIdentityFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        let owners = file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
        let short = try #require(owners.first { $0.name.text == "ValidationSliceFixture" })
        let longer = try #require(owners.first { $0.name.text == "LongerValidationOwner" })
        let nested = try #require(longer.memberBlock.members.first?.decl.as(EnumDeclSyntax.self))
        let shortDeclaration = try #require(short.memberBlock.members.first?.decl.as(StructDeclSyntax.self))
        let longDeclaration = try #require(nested.memberBlock.members.first?.decl.as(StructDeclSyntax.self))
        let shortModel = try CompiledModel(fixtureDeclaration: shortDeclaration)
        let longModel = try CompiledModel(fixtureDeclaration: longDeclaration)
        let shortRun = try #require(try ValidationSliceFixture.Counter.scenarios().first)
        let longRun = try #require(try LongerValidationOwner.ValidationSliceFixture.Counter.scenarios().first)
        try #require(shortModel.program.identity.value == longModel.program.identity.value)
        try #require(shortRun.compilationIdentity == longRun.compilationIdentity)
        _ = try shortModel.render(validation: shortRun)
        _ = try longModel.render(validation: longRun)
        #expect(throws: CompilationDiagnostic.self) { try shortModel.render(validation: longRun) }
        #expect(throws: CompilationDiagnostic.self) { try longModel.render(validation: shortRun) }
    }
}
