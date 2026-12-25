import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// Swift traps on `(i + 1)...n` at `i == n`, so the export guards the range by `i + 1 <= n`, and TLC finds the
    /// assumption false where the app's Swift stops. A check that ran a copy of the formula with an empty range in its
    /// place said the assumption holds; `AssumptionCheckTests.rangeTrap` checks the native side.
    @Test func aTrappingRangeIsNoHeldAssumption() throws {
        let result = Gate.check(source: """
            @TLAModel
            struct RangeTrap {
                @TLAName("N") let n: Int
                @Assumption var ok: Bool {
                    (1...n).allSatisfy { i in ((i + 1)...n).allSatisfy { _ in true } }
                }
            }
            """, file: "RangeTrap.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "RangeTrap" })
        // The definedness guard is its own ASSUME, ahead of the assumption it guards.
        let tla = try model.exported().tla
        #expect(tla.contains("ok_defined == 1 <= N /\\ (\\A i \\in 1..N : i + 1 <= N)"), "\(tla)")
        #expect(tla.contains("ASSUME ok_defined\n\nok =="), "\(tla)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try runTLC(model, in: directory, constants: ["N": 2])
        #expect(run.status != 0, "\(run.stdout)")
        #expect(run.stdout.contains("Assumption") && run.stdout.contains("is false"), "\(run.stdout)")
    }
}
