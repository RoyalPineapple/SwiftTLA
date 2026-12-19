import Foundation
import UpstreamPorts
import Testing
@testable import SwiftTLACompiler
@testable import UpstreamParity

struct KVsnapCorpusRenderingTests {
    @Test("KVsnap compiled bundles define the isolation helpers and keep every property")
    func compiledBundlesPreserveModuleClosureAndProperties() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Examples/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
        let starts = rendered.actions.filter { $0.emittedBaseName == "START" }
        #expect(starts.count == 3)
        #expect(Set(starts.map(\.arguments)) == [[.constant("t1")], [.constant("t2")], [.constant("t3")]])
        let bundle = rendered.tlaBundle
        // The ClientCentric and Util operators are the model's own helper definitions: no module is imported.
        #expect(bundle.imports.isEmpty)
        #expect(!bundle.root.tla.contains("INSTANCE"))
        #expect(bundle.root.tla.contains("\nPermSeqs(members) == (LET RECURSIVE perms(_)"))
        #expect(bundle.root.tla.contains("\nsatisfyIsolationLevel(initialState, transactions, commitTest(_, _)) =="))
        #expect(bundle.root.tla.contains("\nSnapshotIsolation == satisfiesSnapshotIsolation(InitialState({k1, k2}), "))
        #expect(bundle.root.tla.contains("SymmTxId =="))
        #expect(bundle.root.tla.contains("CONSTANTS k1, k2, t1, t2, t3"))
        #expect(bundle.cfg.contains("CONSTANT k1 = k1"))
        #expect(bundle.cfg.contains("SPECIFICATION Spec\n"))
        #expect(bundle.cfg.contains("PROPERTY Termination"))
        #expect(bundle.cfg.contains("CHECK_DEADLOCK TRUE"))
        #expect(!bundle.cfg.contains("SYMMETRY"))
        #expect(bundle.root.tla.contains("InitialState(keys) =="))
        let terminationDefinitions = bundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("Termination ==") }
        try #require(terminationDefinitions.count == 1)
        let termination = try #require(terminationDefinitions.first)

        // Upstream Termination is eventual Done for every ProcSet member. The authored model
        // instantiates that process set with t1, t2 and t3.
        let quantified = #"Termination == <>(\A "#
        let processDomain = #" \in {t1, t2, t3} : "#
        try #require(termination.hasPrefix(quantified))
        let membership = try #require(termination.range(of: processDomain))
        let binder = termination[..<membership.lowerBound].dropFirst(quantified.count)
        try #require(!binder.isEmpty && binder.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" })
        #expect(termination == #"\#(quantified)\#(binder)\#(processDomain)(pc[\#(binder)] = "Done"))"#)
    }

    @Test("KVsnap generated exports retain resolved operations and all selected checks")
    func generatedExportsRetainResolvedOperations() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Examples/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
        let bundle = rendered.tlaBundle
        try bundle.validateDeclaredClosure()
        #expect(bundle.imports.isEmpty)
        #expect(bundle.root.tla.contains("SnapshotIsolation == satisfiesSnapshotIsolation(InitialState({k1, k2}), "))
        #expect(bundle.root.tla.contains("CT_SI(transaction, execution) =="))
        #expect(bundle.cfg.contains("INVARIANT SnapshotIsolation\n"))
        #expect(bundle.cfg.contains("INVARIANT TypeOK\n"))
        #expect(bundle.cfg.contains("PROPERTY Termination\n"))
        #expect(bundle.cfg.contains("CHECK_DEADLOCK TRUE\n"))
        #expect(!bundle.cfg.contains("SYMMETRY"))
    }
}
