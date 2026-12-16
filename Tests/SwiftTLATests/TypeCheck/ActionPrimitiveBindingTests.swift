import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ActionPrimitiveBindingTests {
    @Test(arguments: [("require", "SwiftTLA"), ("assert", "Swift")])
    func shadowedPrimitiveIsRejectedBySourceCompilerAndMacro(_ name: String, _ module: String) throws {
        let fixture = try String(contentsOf: testSourceFile("ActionPrimitiveBindingFixtures.swift"), encoding: .utf8)
        let qualified = fixture.replacingOccurrences(of: "func require(_ condition:", with: "func \(name)(_ condition:")
            .replacingOccurrences(of: "SwiftTLA.require(count == 0)", with: "\(module).\(name)(count == 0)")
        let positive = try CompiledModel(source: qualified, declarationNamed: "QualifiedRequirementModel")
        #expect(try positive.render().actions.contains { $0.sourceName == "increment" })

        let mutant = qualified.replacingOccurrences(of: "\(module).\(name)(count == 0)", with: "\(name)(false)")
        try #require(mutant != qualified)
        let remedy = "Write `\(module).\(name)(...)` to name the model primitive."
        do {
            _ = try CompiledModel(source: mutant, declarationNamed: "QualifiedRequirementModel")
            Issue.record("A nonmutating model member was reinterpreted as a primitive")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source == name)
            #expect(diagnostic.message.contains("'\(name)' is declared in this scope"))
            #expect(diagnostic.nextSafeAction == remedy)
        }

        let file = Parser.parse(source: mutant)
        let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "QualifiedRequirementModel" })
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(members.isEmpty)
        #expect(context.diagnostics.contains { $0.message.contains(remedy) })
    }

    @Test func ordinaryAndQualifiedGuardsReachTheSameState() throws {
        var ordinary = try UnqualifiedRequirementModel.Machine.makeMachine()
        var qualified = try QualifiedRequirementModel.Machine.makeMachine()
        #expect(try ordinary.enabledActions() == [.increment])
        #expect(try qualified.enabledActions() == [.increment])
        try ordinary.send(.increment)
        try qualified.send(.increment)
        #expect(ordinary.state.count == 1)
        #expect(qualified.state.count == 1)
        #expect(try ordinary.enabledActions().isEmpty)
        #expect(try qualified.enabledActions().isEmpty)
    }

    @Test func aLabelledModelHelperKeepsItsOwnBehavior() throws {
        var swift = LabelledRequirementHelperModel()
        swift.increment()
        #expect(swift.count == 8)
        var generated = try LabelledRequirementHelperModel.Machine.makeMachine()
        try generated.send(.increment)
        #expect(generated.state.count == swift.count)
    }

    @Test(arguments: ["Redirect.require(false)", "SwiftTLA.require(false)"])
    func aTypeAndItsAliasAreNotThePrimitiveModule(_ call: String) throws {
        let source = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct GuardModuleBinding {
            enum Redirect {
                static func require(_ condition: Bool) {}
            }
            typealias SwiftTLA = Redirect
            var count: Int = 0

            @Action("increment")
            mutating func increment() {
                \(call)
                count += 1
            }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "GuardModuleBinding")
            Issue.record("A model's nested type was treated as the SwiftTLA module")
        } catch let diagnostic as SourceParseDiagnostic {
            if call.hasPrefix("SwiftTLA.") {
                #expect(diagnostic.source == "SwiftTLA.require")
                #expect(diagnostic.nextSafeAction == "Rename that declaration to use the `SwiftTLA` module qualifier.")
            }
        }
    }
}
