import SwiftTLAGateCore
import Testing

struct ReplyEnablednessGateTests {
    @Test(arguments: ["isEnabled(.action(.ask))", "available"])
    func rejectsCyclesInTypedReplies(_ result: String) throws {
        func source(returning expression: String) -> String {
            """
            @TLAModel struct ReplyCycle {
                private(set) var ticket = 0
                var available: Bool { isEnabled(.action(.ask)) }
                @Action mutating func ask() -> Bool { return \(expression) }
            }
            """
        }
        let control = Gate.check(source: source(returning: "true"), file: "ReplyCycle.swift")
        try #require(control.diagnostics.isEmpty, "\(control.diagnostics)")
        #expect(control.models.count == 1)
        let cyclic = Gate.check(source: source(returning: result), file: "ReplyCycle.swift")
        #expect(cyclic.models.isEmpty)
        #expect(cyclic.diagnostics.contains { $0.message == "Actions cannot ask whether each other is enabled in a cycle." })
    }
}
