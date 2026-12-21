import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct QualifiedPositionTests {
    private func source(claims: String) -> String {
        """
        @TLAModel struct QualifiedProcessPosition {
            private(set) var count = 0

            @Process private static func run() async throws {
                try await start()
                try await finish()
            }

            @TLAName("BeginTurn") @Step private mutating func start() { count += 1 }
            @TLAName("finished") @Step private func finish() {}

            \(claims)
        }
        """
    }

    @Test(arguments: ["position", "self.position"])
    func qualifiedCasesUseGeneratedPositionsAndTheirFormalNames(receiver: String) throws {
        let authored = source(claims: """
            @Reachable var atBeginning: Bool { \(receiver) == Position.start }
            @Reachable var atEnd: Bool { Position.finished == \(receiver) }
            """)
        let result = Gate.check(source: authored, file: "QualifiedProcessPosition.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let process = try #require(model.processes.first)
        #expect(process.positions.cases.map(\.name) == ["start", "finish", "finished"])
        #expect(process.positions.cases.map(\.text) == ["BeginTurn", "finished", "finished_"])

        let beginning = try #require(model.claims.first { $0.name.swift == "atBeginning" })
        let end = try #require(model.claims.first { $0.name.swift == "atEnd" })
        guard case .apply(.equal, let beginningOperands) = beginning.condition.kind, beginningOperands.count == 2,
              case .apply(.equal, let endOperands) = end.condition.kind, endOperands.count == 2,
              case .field(let beginningField) = beginningOperands[0].kind,
              case .enumCase(let beginningCase, let beginningValues) = beginningOperands[1].kind,
              case .enumCase(let endCase, let endValues) = endOperands[0].kind,
              case .field(let endField) = endOperands[1].kind else {
            Issue.record("Expected comparisons between the generated position field and its enum cases.")
            return
        }
        #expect(beginningField == process.position)
        #expect(endField == process.position)
        #expect(beginningOperands[1].type == .enumeration(process.positions))
        #expect(endOperands[0].type == .enumeration(process.positions))
        #expect(beginningCase == 0 && beginningValues.isEmpty)
        #expect(endCase == 2 && endValues.isEmpty)

        let tla = try model.exported().tla
        #expect(tla.contains(#"atBeginning == position = "BeginTurn""#))
        #expect(tla.contains(#"atEnd == "finished_" = position"#))
    }

    @Test(arguments: ["position", "self.position"])
    func aMisspelledQualifiedCaseIsRefused(receiver: String) throws {
        let authored = source(claims: "@Reachable var atEnd: Bool { \(receiver) == Position.finised }")
        let result = Gate.check(source: authored, file: "QualifiedProcessPosition.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first)
        #expect(diagnostic.message == "`Position` has no case `finised`.")
        let bytes = Array(authored.utf8)[diagnostic.span.utf8]
        #expect(String(decoding: bytes, as: UTF8.self) == "Position.finised")
    }
}
