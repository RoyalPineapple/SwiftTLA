@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax

struct GeneratedSequentialMachineTests {
    @Test("a sequential Algorithm advances its typed state")
    func generatedSequentialAlgorithmAdvancesTypedState() throws {

        var machine = try GeneratedSequentialCounter.Machine.makeMachine()
        try machine.step(.increment)
        #expect(machine.state.count == 1)
    }
}
