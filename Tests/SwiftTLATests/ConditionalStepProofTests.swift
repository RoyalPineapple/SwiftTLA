import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

@Suite("Conditional step proof input")
struct ConditionalStepProofTests {

    @Test("A conditional branch reads the value written earlier in its atomic step")
    func generatedConditionalBranches() throws {
        let initial = try ConditionalStepProofModel.Machine.initialMachines()
        #expect(initial.count == 2)
        for machine in initial {
            let successors = try machine.successors(for: .choose)
            #expect(successors.count == 1)
            let successor = try #require(successors.first)
            #expect(successor.state.value == (machine.state.chooseFirst ? 2 : 1))
            #expect(successor.state.chooseFirst == !machine.state.chooseFirst)
            #expect(try !successor.isEnabled(.choose))
        }
        _ = try compiledFixture(ConditionalStepProofModel.self, in: "ConditionalStepProofFixtures.swift").render().tlaBundle.root.tla
    }
}
