@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax

struct GeneratedProcessLocalInvariantTests {
    @Test("compilation preserves process-local invariants")
    func compilationPreservesProcessLocalInvariant() throws {
        let compilation = try syntaxSpecification(GeneratedProcessLocalInvariant.self, in: "GeneratedStateMachineFixtures.swift")
        #expect(compilation.semantics.behavior.invariants.map(\.name) == ["LocalCount", "ControlLocation"])
    }
}
