@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

@Suite("Process counter lowering")
struct ProcessCounterLoweringTests {
    @Test("with several processes, each process's turns read and write only that process's position")
    func eachTurnUsesItsOwnPosition() throws {
        let source = """
        @TLAModel
        struct Pair {
            private(set) var x = 0
            @Process private static func left() async throws { try await a() }
            @Process private static func right() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
        }
        """
        let lowered = try CompiledModel(source: source, declarationNamed: "Pair").parsedSpecification.loweredSourceModel()
        let turns = lowered.actions.filter { !$0.isTermination }
        #expect(!turns.isEmpty)
        for turn in turns {
            let body = String(describing: turn.body)
            let counters = ["position_left", "position_right"].filter { body.contains($0) }
            #expect(!body.contains("programCounter"), "\(turn.name) still reads an unnamed counter")
            #expect(counters.count == 1, "\(turn.name) reads \(counters)")
        }
    }
}
