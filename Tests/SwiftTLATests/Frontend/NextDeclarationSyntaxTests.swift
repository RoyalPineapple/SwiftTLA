import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct NextDeclarationSyntaxTests {
    @Test("The action relation uses the invocation order and never defines Next in terms of itself")
    func nextDefinitions() throws {
        typealias Section = TLAModuleSource.Section
        #expect(try Section.next(invocations: [.reference("Next")]) == nil)
        let empty = try #require(try Section.next(invocations: []))
        let one = try #require(try Section.next(invocations: [.reference("Tick")]))
        let both = try #require(try Section.next(invocations: [.reference("Tick"), .reference("Reset")]))
        for section in [empty, one, both] {
            guard case .syntax = section else {
                Issue.record("Lost typed action relation")
                continue
            }
        }
        #expect(empty.text == "Next == FALSE")
        #expect(one.text == "Next == Tick")
        #expect(both.text == "Next ==\n  \\/ Tick\n  \\/ Reset")
    }
}
