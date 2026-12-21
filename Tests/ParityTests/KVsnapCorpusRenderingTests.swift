import Foundation
import PortRegistry
import PortTestScope
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct KVsnapCorpusRenderingTests {
    @Test("KVsnap compiled bundles define the isolation helpers and keep every property")
    func compiledBundlesPreserveModuleClosureAndProperties() throws {
        let rendered = try renderCorpusValidation(KVsnapChecks.mckVsnap.request)
        let starts = rendered.actions.filter { $0.emittedBaseName == "START" }
        #expect(starts.count == 3)
        #expect(Set(starts.map(\.arguments)) == [[.constant("t1")], [.constant("t2")], [.constant("t3")]])
        let bundle = rendered.tlaBundle
        // The ClientCentric and Util operators are the model's own helper definitions: no module is imported.
        #expect(bundle.imports.isEmpty)
        #expect(!bundle.root.tla.contains("INSTANCE"))
        #expect(bundle.root.tla.contains("\nRECURSIVE PermSeqs_perms(_, _)"))
        #expect(bundle.root.tla.contains("PermSeqs(members) == PermSeqs_perms(members, members)"))
        let isolation = try #require(bundle.root.tla.split(separator: "\n").first { $0.hasPrefix("satisfyIsolationLevel(") })
        #expect(isolation.contains("executions(initialState, "))
        #expect(isolation.contains("CT_SI("))
        #expect(bundle.root.tla.contains("keys == {k1, k2}"))
        #expect(bundle.root.tla.contains("\nSnapshotIsolation == satisfiesSnapshotIsolation(InitialState(keys), "))
        #expect(bundle.root.tla.contains("TxId == Permutations({t1, t2, t3})"))
        #expect(bundle.root.tla.contains("CONSTANTS k1, k2, t1, t2, t3"))
        #expect(bundle.cfg.contains("CONSTANT k1 = k1"))
        #expect(bundle.cfg.contains("SPECIFICATION Spec\n"))
        #expect(bundle.cfg.contains("PROPERTY Termination"))
        #expect(bundle.cfg.contains("CHECK_DEADLOCK TRUE"))
        #expect(!bundle.cfg.contains("SYMMETRY"))
        #expect(bundle.root.tla.contains("InitialState(keys2) =="))
        let terminationDefinitions = bundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("Termination ==") }
        try #require(terminationDefinitions.count == 1)
        let termination = try #require(terminationDefinitions.first)

        // Upstream Termination is eventual Done for every ProcSet member. The authored model
        // instantiates that process set with t1, t2 and t3.
        #expect(bundle.root.tla.contains("transactionIDs == {t1, t2, t3}"))
        #expect(termination == #"Termination == <>(\A id \in transactionIDs : (IF id \in DOMAIN position THEN position[id] ELSE None) = "finished")"#)
    }

    @Test("KVsnap generated exports retain resolved operations and all selected checks")
    func generatedExportsRetainResolvedOperations() throws {
        let rendered = try renderCorpusValidation(KVsnapChecks.mckVsnap.request)
        let bundle = rendered.tlaBundle
        try bundle.validateDeclaredClosure()
        #expect(bundle.imports.isEmpty)
        #expect(bundle.root.tla.contains("SnapshotIsolation == satisfiesSnapshotIsolation(InitialState(keys), "))
        #expect(bundle.root.tla.contains("CT_SI(transaction, execution) =="))
        #expect(bundle.cfg.contains("INVARIANT SnapshotIsolation\n"))
        #expect(bundle.cfg.contains("INVARIANT TypeOK\n"))
        #expect(bundle.cfg.contains("PROPERTY Termination\n"))
        #expect(bundle.cfg.contains("CHECK_DEADLOCK TRUE\n"))
        #expect(!bundle.cfg.contains("SYMMETRY"))
    }
}
