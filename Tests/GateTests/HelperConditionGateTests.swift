import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct HelperConditionGateTests {
    @Test func laterTestsSeeBoundValuesAndShortCircuit() throws {
        let source = """
            @TLAModel struct Responses {
                enum Reply: Hashable { case answer(count: Int), idle }
                private(set) var message = Reply.idle
                private(set) var count = 9
                var accepted: Int {
                    if case let .answer(count) = message, count != 0, 20 / count > 1 { return count }
                    return count
                }
                var observed: Int {
                    guard case .answer(let reply) = message, reply > 0 else { return 0 }
                    return reply
                }
            }
            """
        let result = Gate.check(source: source, file: "Responses.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains("LET count2 == message.count IN count2 /= 0 /\\ SwiftDiv(20, count2) > 1"))
        #expect(tla.contains("THEN LET count3 == message.count IN count3 ELSE count"))
        #expect(tla.contains("THEN LET reply2 == message.count IN reply2 ELSE 0"))
    }

    @Test func laterTestsMustGiveABoolean() {
        let source = """
            @TLAModel struct Wrong {
                private(set) var ready = true
                var value: Int { if ready, 2 { return 1 }; return 0 }
            }
            """
        let result = Gate.check(source: source, file: "Wrong.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("Bool") })
    }
}
