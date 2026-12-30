@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax

struct GeneratedPairPatternTests {
    @Test("a check's step rejects an action with multiple valid successors; an app's step picks one")
    func generatedMachineRejectsAmbiguousPairSelection() throws {
        var machine = try GeneratedPairPattern(configuredWith: .init())
        var picked = machine
        try picked.step(.choose)
        #expect([1, 2].contains(picked.selected))
        do {
            try machine._step(.choose)
            Issue.record("Expected ambiguous action")
        } catch GeneratedMachineError.ambiguousAction {
        } catch {
            Issue.record("Expected ambiguous action, received \(error)")
        }
        #expect(machine.selected == 0)
        let successors = try machine.successors(for: .choose)
        #expect(Set(successors.map { $0.selected }) == [1, 2])
        for successor in successors {
            #expect(try successor.enabledActions() == [.Terminating])
            var terminal = successor
            let selection = terminal.selected
            try terminal.step(.Terminating)
            #expect(selection == terminal.selected)
            #expect(terminal.snapshot == successor.snapshot)
            #expect(try successor.successors(for: .choose).isEmpty)
        }
        #expect(try machine.isEnabled(.choose))
    }
}
