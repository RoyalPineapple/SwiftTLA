import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLANativeCompiler
import Testing

struct GeneratedModelLinkIdentityTests {
    private static func target(named formalName: String, writing value: Int) -> String {
        """
        @TLAModel
        enum Abstract {
            struct State { var value: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case advance }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, named: "\(formalName)") { state in
                    Do(Action.advance, when: state.value == 0) { Assign(state.value, to: \(value)) }
                }
            }
        }
        """
    }

    @Test("the generated refinement uses its authored owner even when another model has the same Swift leaf name",
          arguments: ["Abstract.Machine", "Right.Abstract.Machine"])
    func nestedTargetKeepsItsOwner(_ targetType: String) throws {
        let file = Parser.parse(source: """
            import SwiftTLA
            import SwiftTLAMacros

            enum Right {
                \(Self.target(named: "ExpectedFormalName", writing: 1))

                @TLAModel
                enum Concrete {
                    struct State { var value: Int = 0 }
                    enum Action: String, CaseIterable, Sendable { case advance }
                    static var spec: TLASpec {
                        #spec(State.self, actions: Action.self) { state in
                            Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
                            let abstract = Instance(of: \(targetType).self) {}
                            abstract
                            let Safety = Refinement(instance: abstract) { Map(\\.value, from: state.value) }
                            Safety
                        }
                    }
                }
            }

            enum Wrong {
                \(Self.target(named: "WrongFormalName", writing: 7))
            }
            """)
        func model(in ownerName: String, named modelName: String) throws -> CompiledModel {
            let owner = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
                .first { $0.name.text == ownerName })
            let declaration = try #require(owner.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
                .first { $0.name.text == modelName })
            return try CompiledModel(declaration: declaration)
        }

        let concrete = try model(in: "Right", named: "Concrete")
        let intended = try model(in: "Right", named: "Abstract")
        let wrong = try model(in: "Wrong", named: "Abstract")
        let original = try concrete.render(linking: [intended]).tlaBundle
        #expect(original.tla.contains("abstract == INSTANCE ExpectedFormalName"))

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
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GeneratedModelLinkIdentityFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        let owner = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "ValidationSliceFixture" })
        let declaration = try #require(owner.memberBlock.members.first?.decl.as(EnumDeclSyntax.self))
        let scenario = try #require(try ValidationSliceFixture.Counter.Machine.validationScenarios().first)
        let whole = try CompiledModel(declaration: declaration)
        let slice = try CompiledModel(source: declaration.trimmedDescription, declarationNamed: "Counter")
        let alteredText = declaration.trimmedDescription.replacingOccurrences(of: "to: 1", with: "to: 7")
        let altered = try CompiledModel(source: alteredText, declarationNamed: "Counter")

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
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GeneratedModelLinkIdentityFixtures.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let relocated = source.replacingOccurrences(of: "enum ValidationSliceFixture {", with: "enum DifferentValidationOwner {")
        let file = Parser.parse(source: relocated)
        let owner = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "DifferentValidationOwner" })
        let declaration = try #require(owner.memberBlock.members.first?.decl.as(EnumDeclSyntax.self))
        let scenario = try #require(try ValidationSliceFixture.Counter.Machine.validationScenarios().first)
        let candidate = try CompiledModel(declaration: declaration)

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
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GeneratedModelLinkIdentityFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        let owners = file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
        let short = try #require(owners.first { $0.name.text == "ValidationSliceFixture" })
        let longer = try #require(owners.first { $0.name.text == "LongerValidationOwner" })
        let nested = try #require(longer.memberBlock.members.first?.decl.as(EnumDeclSyntax.self))
        let shortDeclaration = try #require(short.memberBlock.members.first?.decl.as(EnumDeclSyntax.self))
        let longDeclaration = try #require(nested.memberBlock.members.first?.decl.as(EnumDeclSyntax.self))
        let shortModel = try CompiledModel(declaration: shortDeclaration)
        let longModel = try CompiledModel(declaration: longDeclaration)
        let shortRun = try #require(try ValidationSliceFixture.Counter.Machine.validationScenarios().first)
        let longRun = try #require(try LongerValidationOwner.ValidationSliceFixture.Counter.Machine.validationScenarios().first)
        try #require(shortModel.program.identity.value == longModel.program.identity.value)
        try #require(shortRun.compilationIdentity == longRun.compilationIdentity)
        _ = try shortModel.render(validation: shortRun)
        _ = try longModel.render(validation: longRun)
        #expect(throws: CompilationDiagnostic.self) { try shortModel.render(validation: longRun) }
        #expect(throws: CompilationDiagnostic.self) { try longModel.render(validation: shortRun) }
    }
}
