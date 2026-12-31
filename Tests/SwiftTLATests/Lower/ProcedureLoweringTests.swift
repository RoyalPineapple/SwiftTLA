import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity
import SwiftTLAExport
import SwiftTLAMacros

@Suite("Procedure Lowering")
struct ProcedureLoweringTests {
    @Test("generated projection distinguishes the same label in different procedures")
    func generatedProjectionPreservesScopedControlLocations() throws {
        let program = try compiledFixture(ScopedControlProjectionMachine.self, in: "ScopedControlProjectionFixtures.swift").program
        func formalName(ofProcedure name: String) throws -> String {
            let location = try #require(program.layout.controlLocations.first {
                guard case .procedure(_, let ownerName) = $0.owner else { return false }
                return ownerName == name && $0.sourceName == "enter"
            })
            return location.formalName
        }
        var machine = try ScopedControlProjectionMachine(configuredWith: .init())
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))

        try machine.step(.start)
        let outer = try #require(machine.formalProjection(of: machine.snapshot).value(for: pc))
        try machine.step(.procedure_outer_enter)
        let nested = try machine.formalProjection(of: machine.snapshot)
        let inner = try #require(nested.value(for: pc))

        #expect(outer == .string(try formalName(ofProcedure: "outer")))
        #expect(inner == .string(try formalName(ofProcedure: "inner")))
        #expect(nested.value(for: stack) == .tuple([
            .record(["procedure": .string("inner"), "pc": .string("resume")]),
            .record(["procedure": .string("outer"), "pc": .string("finish")])
        ]))
        try machine.step(.procedure_inner_enter)
        #expect(try machine.enabledActions() == [.procedure_outer_resume])
        try machine.step(.procedure_outer_resume)
        #expect(try machine.enabledActions() == [.finish])
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: stack) == .tuple([]))
    }
}

private enum ProcedureLoweringTestError: Error {
    case expectedFunction
}
