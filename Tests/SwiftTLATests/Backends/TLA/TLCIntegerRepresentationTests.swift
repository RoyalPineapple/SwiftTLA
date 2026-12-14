@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

struct TLCIntegerRepresentationTests {
    @Test("Pinned TLC distinguishes an ordinary Int32 crossing from a model violation and unrelated tool failure",
          .enabled(if: pinnedTLCIsInstalled))
    func ordinaryIntegerLimit() throws {
        let start = Int(Int32.max)
        #expect(start + 1 == 2_147_483_648)
        let config = """
        INIT Init
        NEXT Next
        CHECK_DEADLOCK FALSE
        """
        func run(_ expression: String) throws -> (TLCExecutionOutcome, String) {
            let source = """
            ---- MODULE OrdinaryIntegerLimit ----
            EXTENDS Integers
            VARIABLE x
            Init == x = \(start)
            Next == x' = \(expression)
            ====
            """
            return try pinnedTLCRun(modules: [("OrdinaryIntegerLimit", source)],
                root: "OrdinaryIntegerLimit", cfg: config, id: "ordinary-integer-limit")
        }
        let (safe, safeLog) = try run("x + 0")
        #expect(safe == .completed, "\(safeLog)")
        let (wide, wideLog) = try run("x + 1")
        guard case .integerRepresentationLimit(let attempted, _) = wide else {
            Issue.record("Expected a diagnosed TLC representation limit.\n\(wideLog)")
            return
        }
        #expect(attempted == "2147483647+1", "\(wideLog)")
        let (other, otherLog) = try run(#"x \div 0"#)
        guard case .failed = other else {
            Issue.record("An unrelated evaluation fault must remain a failed TLC run.\n\(otherLog)")
            return
        }
        #expect(otherLog.contains("The second argument"), "\(otherLog)")
    }
}
