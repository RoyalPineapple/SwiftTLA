import Foundation
import SwiftTLAGateCore
import Testing

/// Models from the soundness reviews in which a step refused after it had written, so a run in place left half a step
/// done. Each is now a compile error at the authored line: the rule reads the step in Swift order, with helpers, member
/// actions and `@Outputs(of:)` methods inlined, however deep.
struct LateRefusalCaseTests {
    static let cases = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("LateRefusalCases")

    static let atCall = "This call can say no"
    static let inOutputs = "An `@Outputs(of:)` method cannot say no"

    @Test(arguments: [
        // A holder's output method refuses after its member's turn wrote.
        ("A_HandlerRefuse", "try #when(open)", inOutputs),
        ("A2_ArmedTicker", "try #when(open)", inOutputs),
        ("A3_EmitThenRefuse", "try #when(open)", inOutputs),
        ("H_TwoMembers", "try #when(open)", inOutputs),
        ("I_HandlerChain", "try #when(open)", inOutputs),
        // The member's turn reaches a refusal through a call: the call is the error.
        ("C_CallThenHandler", "try bell.ring()", atCall),
        ("J_TwoDown", "try inner.ring()", atCall),
        // Two levels down: the middle holder's output method refuses inside its own `bump`.
        ("ThreeDown", "inner.bump()", atCall),
        // Two member calls in a row; the second refuses through a helper (G26) or a nested member (G27).
        ("G26", "try b.bump()", atCall),
        ("G27", "try mid.bump()", atCall)
    ])
    func aRefusalAfterAWriteIsACompileError(file: String, line: String, message: String) throws {
        let source = try String(contentsOf: Self.cases.appendingPathComponent(file + ".swift"), encoding: .utf8)
        let first = try #require(Gate.check(source: source, file: file + ".swift").diagnostics.first)
        let bytes = Array(source.utf8)
        #expect(String(decoding: bytes[first.span.utf8], as: UTF8.self).hasPrefix(line), "\(first)")
        #expect(first.message.hasPrefix(message), "\(first)")
    }

    /// Four holders whose output methods say no, which ran in place and trapped: the attached macro refuses each one,
    /// so a target without the module gate cannot build them either. The chain's refusal sits in its own method.
    @Test func everyRefusingOutputMethodIsRefused() throws {
        let file = "RefusingHandlers"
        let source = try String(contentsOf: Self.cases.appendingPathComponent(file + ".swift"), encoding: .utf8)
        let refused = Gate.check(source: source, file: file + ".swift").diagnostics.filter { $0.message.hasPrefix(Self.inOutputs) }
        let bytes = Array(source.utf8)
        #expect(refused.map { String(decoding: bytes[$0.span.utf8], as: UTF8.self) }
            == ["try #when(open)", "try #when(open)", "try #when(value == 1)", "try #when(open)"], "\(refused)")
    }
}
