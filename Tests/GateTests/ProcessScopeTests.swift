import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ProcessScopeTests {
    private func checked(_ source: String) throws -> Model {
        let result = Gate.check(source: source, file: "Scoped.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func aReturnAfterAnIfReadsTheOuterValue() throws {
        let model = try checked("""
            @TLAModel struct Scoped {
                private(set) var result = false
                private(set) var seen = false
                @Process private static func run() async throws {
                    if try await check() { try await finish() }
                }
                @Step private mutating func check() -> Bool {
                    if !seen {
                        let result = true
                        seen = result
                    } else { return false }
                    return result
                }
                @Step private mutating func finish() { result = true }
            }
            """)
        let check = try #require(model.actions.first)
        guard case .branch(_, let yes, _, _) = check.body.last,
              case .branch(let test, _, _, _) = yes.last, case .field(let field) = test.kind else {
            Issue.record("Expected a second branch testing the outer result field")
            return
        }
        #expect(model.fields[field.index].name.swift == "result")
        #expect(try model.exported().tla.contains("IF result THEN"))
    }

    @Test(arguments: ["", "if done { break }"])
    func aKeptBoolCannotMakeTheProcessSpin(body: String) throws {
        let source = """
            @TLAModel struct Spin {
                private(set) var ready = true
                @Process private static func run() async throws {
                    let done = try await stop()
                    let flag = try await sample()
                    while flag { \(body) }
                }
                @Step private func stop() -> Bool { !ready }
                @Step private func sample() -> Bool { ready }
            }
            """
        let result = Gate.check(source: source, file: "Spin.swift")
        let error = try #require(result.diagnostics.first)
        #expect(error.message.contains("Each path back to a process loop must await a step."))
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == "while")
    }
}
