import Foundation
import SwiftTLAExport
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The fixtures in FormalNameClashFixtures.swift: the export and the checked machine name them alike.
struct FormalNameClashTests {
    private func exportedNames(_ declaration: String) throws -> (action: String?, field: String?) {
        let file = testSourceFile("Semantics/FormalNameClashFixtures.swift")
        let exported = try checkedModel(source: String(contentsOf: file, encoding: .utf8), declaration: declaration,
                                        file: file.path).exported()
        return (exported.identifiers.actions.first { $0.value == "number" || $0.value == "numberIt" }?.key.text,
                exported.identifiers.variables.first { $0.value == "number" }?.key.text)
    }

    @Test("an exact action name keeps it; the field yields")
    func exactAction() throws {
        let names = try exportedNames("ClashingExactAction")
        #expect(names.action == "number" && names.field == "number2")
        let machine = try ClashingExactAction.Machine.makeMachine()
        #expect(try machine.formalCall(for: .numberIt) == FormalActionCall(name: "number", arguments: []))
        let token = try #require(TLAStateProjection.Token(validating: "number2"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .int(0))
    }

    @Test("an exact step name keeps it; the field yields")
    func exactStep() throws {
        let names = try exportedNames("ClashingExactStep")
        #expect(names.action == "number" && names.field == "number2")
        let machine = try ClashingExactStep.Machine.makeMachine()
        #expect(try machine.formalCall(for: .numberIt) == FormalActionCall(name: "number", arguments: []))
        let token = try #require(TLAStateProjection.Token(validating: "number2"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .int(0))
    }

    @Test("a plain action named like a field keeps its name; the field yields")
    func plainAction() throws {
        let names = try exportedNames("ClashingPlainAction")
        #expect(names.field == "number2")
        let machine = try ClashingPlainAction.Machine.makeMachine()
        let token = try #require(TLAStateProjection.Token(validating: "number2"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .int(0))
    }
}
