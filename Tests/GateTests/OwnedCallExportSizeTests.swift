import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// An owned member's action whose `if`s each say something is written into its holder's step once, with each output's
/// handler once: the export grows with the member's statements, not with the paths through them. The holder's handlers
/// still see what Swift shows them: the member's step has ended when they run.
struct OwnedCallExportSizeTests {
    /// A member that says one of two things at each of `count` `if`s, and counts them; a holder that writes each
    /// output it hears as a digit, and when it `peeks`, also the member's count as it reads it.
    static func source(count: Int, peeks: Bool) -> String {
        let flags = (1...count).map { "f\($0)" }
        let parameters = flags.map { "@In([false, true]) \($0): Bool" }.joined(separator: ", ")
        let arguments = flags.map { "\($0): \($0)" }.joined(separator: ", ")
        let steps = (1...count).map { index in
            """
                    if f\(index) { outputs.hit(at: \(index)) } else { outputs.miss(at: \(index)) }
                    count += 1
            """
        }.joined(separator: "\n")
        return """
            @TLAModel
            struct Chain {
                @Outputs enum Output: Hashable, Sendable { case hit(at: Int), miss(at: Int) }
                private(set) var count = 0
                @Action mutating func run(\(parameters)) {
            \(steps)
                }
            }

            @TLAModel
            struct Listener {
                @Owned private(set) var chain = Chain()
                private(set) var heard = 0
                private(set) var seen = 0
                @Action mutating func go(\(parameters)) throws {
                    try #when(heard == 0)
                    try chain.run(\(arguments))
                }
                @Outputs(of: \\Self.chain)
                private mutating func listen(_ output: Chain.Output) {
                    switch output {
                    case .hit(let at): heard = heard * 10 + at
                    case .miss(let at): heard = heard * 10 + at + 5
                    }
            \(peeks ? "        seen = chain.count" : "")
                }
            }
            """
    }

    static func listener(count: Int, peeks: Bool) throws -> Model {
        let result = Gate.check(source: source(count: count, peeks: peeks), file: "Listener.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "Listener" })
    }

    /// Before, every `if` doubled the step: eight `if`s wrote 2^8 handler sequences, sixteen times four `if`s'.
    @Test func theExportGrowsWithTheIfsNotThePaths() throws {
        let four = try Self.listener(count: 4, peeks: false).exported().tla.utf8.count
        let eight = try Self.listener(count: 8, peeks: false).exported().tla.utf8.count
        #expect(eight < 3 * four, "four ifs: \(four) bytes, eight ifs: \(eight) bytes")
    }

    /// Each path's digits, and what the handlers read of the member: its count once its step has ended.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil), arguments: [false, true])
    func handlersRunAfterTheMembersStep(peeks: Bool) throws {
        let model = try Self.listener(count: 3, peeks: peeks)
        let found = try CompositionShapeTLCTests().graph(of: model, using: CheckedOutputTLCTests())
        let start = "chain=[count|->0],heard=0,seen=0"
        var expected: Set<String> = [start]
        for first in [1, 6] {
            for second in [2, 7] {
                for third in [3, 8] {
                    let heard = first * 100 + second * 10 + third
                    expected.insert("\(start) -go-> chain=[count|->3],heard=\(heard),seen=\(peeks ? 3 : 0)")
                }
            }
        }
        #expect(found == expected, "only TLC: \(found.subtracting(expected).sorted()) only expected: \(expected.subtracting(found).sorted())")
    }
}
