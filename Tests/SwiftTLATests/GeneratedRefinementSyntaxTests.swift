import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct GeneratedRefinementSyntaxTests {
    @Test("An instance in a comment cannot supply the live refinement, and swapping two valid substitutions changes it")
    func bindsActualInstance() throws {
        let x = try TLAExpressionSource.reference("x").refinementOperand()
        let y = try TLAExpressionSource.reference("y").refinementOperand()
        let original = try TLAModuleSource.Section.instance("Copy", of: "Target", bindings: [("a", x), ("b", y)])
        let swapped = try TLAModuleSource.Section.instance("Copy", of: "Target", bindings: [("a", y), ("b", x)])
        let module = TLAModuleSource(name: "Host", extends: [], body: ["(*", original.text, "*)"])
        #expect(!module.containsInstance(original))
        let linked = module.appending(sections: [original])
        #expect(linked.containsInstance(original))
        #expect(!linked.containsInstance(swapped))
        #expect(original.text == "Copy == INSTANCE Target WITH a <- (x), b <- (y)")
        let frame = try original.initialAndNextRefinement("Check", through: "Copy",
            targetVariables: ["b", "a"], bindings: ["a": x, "b": y])
        guard case .syntax = original, case .syntax = frame else {
            Issue.record("Expected a typed instance and temporal property")
            return
        }
        #expect(frame.text == "Check == Copy!Init /\\ [][Copy!Next]_<<(y), (x)>>")
    }
}
