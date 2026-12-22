import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
@testable import UpstreamParity
import Testing

struct GeneratedModelLinkIdentityTests {
    private static func target(named formalName: String, writing value: Int) -> String {
        """
        @TLAName("\(formalName)") @TLAModel
        struct Abstract {
            private(set) var value: Int = 0

            @Action mutating func advance() throws {
                try #when(value == 0)
                value = \(value)
            }
        }
        """
    }

    @Test("the generated refinement uses its authored owner even when another model has the same Swift leaf name",
          arguments: ["Abstract", "Right.Abstract"])
    func nestedTargetKeepsItsOwner(_ targetType: String) throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            enum Right {
                \(Self.target(named: "ExpectedFormalName", writing: 1))

                @TLAModel
                struct Concrete {
                    private(set) var value: Int = 0

                    @Action mutating func advance() throws {
                        try #when(value == 0)
                        value = 1
                    }

                    @TLAName("Safety") @Refinement var abstract: \(targetType) { \(targetType)(value: value) }
                }
            }

            enum Wrong {
                \(Self.target(named: "WrongFormalName", writing: 7))
            }
            """
        let intended = Self.target(named: "ExpectedFormalName", writing: 1)
        let wrong = Self.target(named: "WrongFormalName", writing: 7)
        let onlyIntended = source.replacingOccurrences(of: wrong, with: "")
        let original = try checkedModel(source: onlyIntended, declaration: "Right.Concrete").exported()
        #expect(original.tla.contains(" == INSTANCE ExpectedFormalName"))
        let imported = try #require(original.imports.first?.value)
        #expect(imported.tla.contains("value' = 1"))

        let replaced = Gate.check(source: source.replacingOccurrences(of: intended, with: ""), file: "Concrete.swift")
        #expect(replaced.declarations.map(\.record.name) == ["Wrong.Abstract"])
        let diagnostic = try #require(replaced.diagnostics.first)
        #expect(diagnostic.message.contains("`\(targetType)` is not a `@TLAModel`"))
        let withSibling = try checkedModel(source: source, declaration: "Right.Concrete").exported()
        #expect(withSibling.tla == original.tla)
        #expect(withSibling.imports.mapValues(\.tla) == original.imports.mapValues(\.tla))
    }

    private func render<Scenario: ModelValidationScenario>(_ source: String, _ scenario: Scenario) throws -> TLAModuleBundle {
        let result = Gate.check(source: source, file: "Counter.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try CheckedGraphSpecification(result: result, identity: .init(value: scenario.compilationIdentity), scenario: scenario).tlaBundle
    }

    @Test("a nested validation can render from its unchanged declaration slice")
    func typedValidationAcceptsDeclarationSlice() throws {
        let url = testSourceFile("GeneratedModelLinkIdentityFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        let owner = try #require(file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "ValidationSliceFixture" })
        let declaration = try #require(owner.memberBlock.members.first?.decl.as(StructDeclSyntax.self))
        let scenario = try #require(try ValidationSliceFixture.Counter.scenarios().first)
        let slice = declaration.trimmedDescription
        let altered = slice.replacingOccurrences(of: "value = 1", with: "value = 7")
        try #require(altered != slice)
        let expected = try #require(ValidationSliceFixture.Counter._swiftTLADeclaration)
        #expect(expected.name == "ValidationSliceFixture.Counter")
        let current = try #require(Gate.check(source: slice, file: "Slice.swift").declarations.first)
        let changed = try #require(Gate.check(source: altered, file: "Slice.swift").declarations.first)
        #expect(current.record.digest == expected.digest)
        #expect(changed.record.digest != expected.digest)
        let baseline = try render(file.description, scenario)
        #expect(try render(slice, scenario) == baseline)
        #expect(throws: EvidenceFormatError.invalidField(record: scenario.name, field: "model declaration " + expected.name)) {
            try render(altered, scenario)
        }
        let result = Gate.check(source: slice, file: "Slice.swift")
        #expect(throws: EvidenceFormatError.invalidField(record: scenario.name, field: "compiled validation identity")) {
            try CheckedGraphSpecification(result: result, identity: .init(value: "unrelated"), scenario: scenario)
        }
    }

    @Test("a typed validation rejects the same declaration under a different enclosing owner")
    func typedValidationRejectsDifferentEnclosingOwner() throws {
        let url = testSourceFile("GeneratedModelLinkIdentityFixtures.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let relocated = source.replacingOccurrences(of: "enum ValidationSliceFixture {", with: "enum DifferentValidationOwner {")
        let scenario = try #require(try ValidationSliceFixture.Counter.scenarios().first)
        let expected = try #require(ValidationSliceFixture.Counter._swiftTLADeclaration)
        let candidate = try #require(Gate.check(source: relocated, file: "Relocated.swift").declarations.first)
        #expect(candidate.record.name == "DifferentValidationOwner.Counter")
        #expect(candidate.record.digest == expected.digest)
        #expect(throws: EvidenceFormatError.invalidField(record: scenario.name, field: "model declaration " + expected.name)) {
            try render(relocated, scenario)
        }
    }

    @Test("typed validation compares the complete enclosing path when owners share a suffix")
    func typedValidationRejectsOverlappingEnclosingOwners() throws {
        let url = testSourceFile("GeneratedModelLinkIdentityFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
        let owners = file.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
        let short = try #require(owners.first { $0.name.text == "ValidationSliceFixture" })
        let longer = try #require(owners.first { $0.name.text == "LongerValidationOwner" })
        let shortRun = try #require(try ValidationSliceFixture.Counter.scenarios().first)
        let longRun = try #require(try LongerValidationOwner.ValidationSliceFixture.Counter.scenarios().first)
        let shortModel = try #require(ValidationSliceFixture.Counter._swiftTLADeclaration)
        let longModel = try #require(LongerValidationOwner.ValidationSliceFixture.Counter._swiftTLADeclaration)
        try #require(shortModel.digest == longModel.digest)
        try #require(shortRun.compilationIdentity == longRun.compilationIdentity)
        #expect(longModel.name == "LongerValidationOwner.ValidationSliceFixture.Counter")
        #expect(try render(short.description, shortRun) == render(file.description, shortRun))
        #expect(try render(longer.description, longRun) == render(file.description, longRun))
        #expect(throws: EvidenceFormatError.invalidField(record: longRun.name, field: "model declaration " + longModel.name)) {
            try render(short.description, longRun)
        }
        #expect(throws: EvidenceFormatError.invalidField(record: shortRun.name, field: "model declaration " + shortModel.name)) {
            try render(longer.description, shortRun)
        }
    }
}

private extension ValidationSliceFixture.Counter {
    static func scenarios() throws -> [CheckRequest<Machine>] { [.init("safety", checking: [.bounded])] }
}

private extension LongerValidationOwner.ValidationSliceFixture.Counter {
    static func scenarios() throws -> [CheckRequest<Machine>] { [.init("safety", checking: [.bounded])] }
}
