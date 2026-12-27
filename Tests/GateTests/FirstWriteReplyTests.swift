import SwiftTLAGateCore
import Testing

struct FirstWriteReplyTests {
    @Test(arguments: [
        "try #when(!waiting.isEmpty); let value = 1",
        "let value = try #oneOf(waiting)"
    ])
    func aConditionalHelperWriteClosesBindingBeforeAnOwnedReply(_ selection: String) throws {
        let write = "if !recorded { mark() }"
        let call = "let answer = try store.take()"
        func source(_ body: String) -> String {
            """
            @TLAModel struct Stock {
                private(set) var waiting: Set<Int> = [1]
                @Action mutating func take() throws(Refusal) -> Int {
                    \(selection)
                    waiting = []
                    return value
                }
            }

            @TLAModel struct Desk {
                @Owned private(set) var store = Stock()
                private(set) var recorded = false
                private(set) var last = 0

                private mutating func mark() { recorded = true }

                @Action mutating func request() throws(Refusal) {
                    \(body)
                    last = answer
                }
            }
            """
        }

        let early = Gate.check(source: source("\(call)\n        \(write)"), file: "Desk.swift")
        try #require(early.diagnostics.isEmpty, "\(early.diagnostics)")
        let late = source("\(write)\n        \(call)")
        let errors = Gate.check(source: late, file: "Desk.swift").diagnostics.filter { $0.severity == .error }
        try #require(errors.count == 1, "\(errors)")
        let diagnostic = errors[0]
        #expect(diagnostic.message.hasPrefix("This call can say no"), "\(diagnostic)")
        #expect(String(decoding: Array(late.utf8)[diagnostic.span.utf8], as: UTF8.self) == call)
    }
}
