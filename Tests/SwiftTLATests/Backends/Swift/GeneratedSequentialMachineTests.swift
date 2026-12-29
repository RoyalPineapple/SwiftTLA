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

        var machine = GeneratedSequentialCounter()
        try machine.step(.increment)
        #expect(machine.count == 1)
    }
}
