import SwiftTLA
import SwiftTLANativeCompiler
import Testing

/// The TLA+ module and TLC configuration of a pair of machines.
struct PairedMachineExportTests {
    private func rendered() throws -> TLAModuleBundle {
        try compiledFixture(LendingDesk.self, in: "PairedMachineCheckingFixtures.swift").render().tlaBundle
    }

    @Test("the pair renders one module: both models' variables, the two queues and the delivery steps")
    func rendersOneModule() throws {
        let module = try rendered().tla

        // `requestedEffects` holds the unwired requests of the step, as in a single model with effects.
        #expect(module.contains("\nVARIABLES deskPhase, borrowerPhase, deskOutbox, borrowerOutbox, requestedEffects\n"))
        #expect(module.contains("""
            Next ==
              \\/ desk_open
              \\/ desk_close
              \\/ desk_requested
              \\/ borrower_request
              \\/ borrower_received
              \\/ borrower_giveBack
              \\/ deliver_desk_recall
              \\/ discard_desk_recall
              \\/ deliver_borrower_request

            """))
        // A delivery is fair. For the discarding wire, the delivery or the discard is.
        let frame = "<<deskPhase, borrowerPhase, deskOutbox, borrowerOutbox, requestedEffects>>"
        #expect(module.contains("  /\\ WF_\(frame)((deliver_desk_recall \\/ discard_desk_recall))\n"))
        #expect(module.contains("  /\\ WF_\(frame)(deliver_borrower_request)\n"))
        #expect(module.contains("\nNoQueueOverfill == (IF (Len(deskOutbox) <= 2) THEN (Len(borrowerOutbox) <= 2) ELSE FALSE)\n"))
    }

    @Test("the pair's configuration checks its rules and the two built-in checks")
    func configurationChecksThePair() throws {
        let lines = try rendered().cfg.split(separator: "\n").map(String.init)

        #expect(lines.first == "SPECIFICATION Spec")
        for check in ["INVARIANT HeldBookNeedsOpenDesk", "INVARIANT NoUnacceptedMessage", "INVARIANT NoQueueOverfill",
                      "PROPERTY RecallArrives"] {
            #expect(lines.contains(check), "\(check)")
        }
    }

    @Test("compiling the pair twice gives the same module")
    func rendersTheSameModuleTwice() throws {
        let first = try rendered(), second = try rendered()

        #expect(first.tla == second.tla)
        #expect(first.cfg == second.cfg)
    }
}
