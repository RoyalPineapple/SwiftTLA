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
        // The macro refuses the method's own `#when`, so no read can miss it.
        ("A_HandlerRefuse", "#when(open)", inOutputs),
        ("A2_ArmedTicker", "#when(open)", inOutputs),
        ("A3_EmitThenRefuse", "#when(open)", inOutputs),
        ("H_TwoMembers", "#when(open)", inOutputs),
        ("I_HandlerChain", "#when(open)", inOutputs),
        // The member's turn reaches a refusing output method through a call; the method is refused.
        ("C_CallThenHandler", "#when(open)", inOutputs),
        ("J_TwoDown", "#when(open)", inOutputs),
        // Two levels down: the middle holder's output method refuses inside its own `bump`.
        ("ThreeDown", "#when(open)", inOutputs),
        // Two member calls in a row; the second refuses through a helper (G26) or a nested member (G27).
        ("G26", "try b.bump()", atCall),
        ("G27", "try mid.bump()", atCall),
        // The review of the app entry points: a holder writes, then its member's action refuses once the member ticked.
        ("Clock2", "try k.reset()", atCall)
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
            == ["#when(open)", "#when(open)", "#when(value == 1)", "#when(open)"], "\(refused)")
    }
}
