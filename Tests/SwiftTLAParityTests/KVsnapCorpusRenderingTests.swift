import Foundation
import UpstreamPorts
import Testing
@testable import SwiftTLACompiler
@testable import UpstreamParity

struct KVsnapCorpusRenderingTests {
    @Test("KVsnap compiled bundles define the isolation helpers and keep every property")
    func compiledBundlesPreserveModuleClosureAndProperties() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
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
        #expect(bundle.root.tla.contains("CONSTANTS NoVal, k1, k2, t1, t2, t3"))
        #expect(bundle.cfg.contains("CONSTANT k1 = k1"))
        let plusCalBundle = try rendered.plusCalBundle()
        for configuration in [bundle.cfg, plusCalBundle.cfg] {
            #expect(configuration.contains("SPECIFICATION Spec\n"))
            #expect(configuration.contains("PROPERTY Termination"))
            #expect(configuration.contains("CHECK_DEADLOCK TRUE"))
            #expect(!configuration.contains("SYMMETRY"))
        }
        let plusCal = plusCalBundle.root.tla
        #expect(plusCal.contains("EXTENDS"))
        #expect(plusCalBundle.imports.isEmpty)
        #expect(plusCal.contains("InitialState(keys) =="))
        #expect(plusCal.contains("SnapshotIsolation == satisfiesSnapshotIsolation(InitialState({k1, k2}), "))
        // The pinned upstream translation defines Termination within these markers. Re-translating
        // the fair process replaces our definition, so no copy may occur outside the translation.
        let lines = plusCal.split(separator: "\n")
        let begin = try #require(lines.firstIndex(of: "\\* BEGIN TRANSLATION"))
        let end = try #require(lines.firstIndex(of: "\\* END TRANSLATION"))
        #expect(lines[..<begin].contains { $0.hasPrefix("fair process (") && $0.hasSuffix(#"\in {t1, t2, t3})"#) })
        let terminationDefinitions = lines.indices.filter { lines[$0].drop(while: \.isWhitespace).hasPrefix("Termination ==") }
        try #require(terminationDefinitions.count == 1)
        let definitionIndex = try #require(terminationDefinitions.first)
        #expect(begin < definitionIndex && definitionIndex < end)
        let termination = lines[definitionIndex]
        #expect(bundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("Termination ==") } == [termination])

        // Upstream Termination is eventual Done for every ProcSet member. The authored model
        // instantiates that process set with t1, t2 and t3.
        let quantified = #"Termination == <>(\A "#
        let processDomain = #" \in {t1, t2, t3} : "#
        try #require(termination.hasPrefix(quantified))
        let membership = try #require(termination.range(of: processDomain))
        let binder = termination[..<membership.lowerBound].dropFirst(quantified.count)
        try #require(!binder.isEmpty && binder.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" })
        #expect(termination == #"\#(quantified)\#(binder)\#(processDomain)(pc[\#(binder)] = "Done"))"#)
        let initialState = try #require(plusCal.range(of: "InitialState(keys) =="))
        let algorithm = try #require(plusCal.range(of: "(*--algorithm KVsnap {"))
        #expect(initialState.lowerBound < algorithm.lowerBound)
    }

    @Test("KVsnap generated exports retain resolved operations and all selected checks")
    func generatedExportsRetainResolvedOperations() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
        for bundle in [rendered.tlaBundle, try rendered.plusCalBundle()] {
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
}
