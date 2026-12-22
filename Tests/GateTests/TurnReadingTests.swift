import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing

/// How the gate reads a process's turns: the helpers a turn runs as statements, where `break` is accepted, the
/// continuation after a procedure that never returns, and the names of the machine's copies.
struct TurnReadingTests {
    private func check(_ members: String) -> Gate.Result {
        Gate.check(source: """
            @TLAModel struct M {
                enum Phase: String, CaseIterable { case idle, busy }
                private(set) var count = 0
                private(set) var flag = false
                private(set) var phase: Phase = .idle
            \(members)
            }
            """, file: "M.swift")
    }

    #if os(macOS) || os(Linux)
    @Test("A procedure that never returns still has its continuation read")
    func continuationAfterAnEndlessProcedure() async {
        await #expect(processExitsWith: .success) {
            let result = Gate.check(source: """
                @TLAModel struct M {
                    private(set) var count = 0
                    @Process private static func run() async throws {
                        try await start()
                        try await work()
                        count += 1
                    }
                    @Step private mutating func start() { count = 1 }
                    private mutating func work() async {
                        while true { await tick() }
                    }
                    @Step private mutating func tick() { count = (count + 1) % 3 }
                }
                """, file: "M.swift")
            precondition(result.diagnostics.isEmpty, "\(result.diagnostics)")
        }
    }
    #endif
}
