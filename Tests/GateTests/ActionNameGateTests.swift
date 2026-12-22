import SwiftTLAGateCore
import Testing

/// Enabledness, fairness and output reads select an action by its Swift name, so two actions may not share one.
struct ActionNameGateTests {
    @Test func twoActionsThatShareASwiftNameAreRefused() {
        let result = Gate.check(source: """
            @TLAModel struct Sender {
                private(set) var sent = 0
                @TLAName("SendOne") @Action mutating func send(@In(1...2) one value: Int) { sent = value }
                @TLAName("SendTwo") @Action mutating func send(@In(1...2) two value: Int) { sent = value }
            }
            """, file: "Sender.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("Two actions are named `send`") }, "\(result.diagnostics)")
    }
}
