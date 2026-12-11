import UpstreamPorts
import Testing
@testable import UpstreamParity

struct KVsnapCorpusRenderingTests {
    @Test("KVsnap compiled bundles preserve module closure and properties")
    func compiledBundlesPreserveModuleClosureAndProperties() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
        let starts = rendered.actions.filter { $0.emittedBaseName == "START" }
        #expect(starts.count == 3)
        #expect(Set(starts.map(\.arguments)) == [[.constant("t1")], [.constant("t2")], [.constant("t3")]])
        let bundle = rendered.tlaBundle
        // A model with an algorithm writes no INSTANCE line: its ClientCentric operators are typed copies under
        // the operators' names with a suffix (the bare names belong to the extended modules).
        #expect(!bundle.root.tla.contains("INSTANCE"))
        #expect(bundle.imports.map(\.name) == ["Folds", "Functions", "Util"])
        #expect(bundle.root.tla.contains("\nSnapshotIsolation == (\\A _process \\in {t1, t2, t3} : SnapshotIsolation_1(InitialState, Range_1(ops)))\n"))
        #expect(bundle.root.tla.contains("CONSTANTS NoVal, k1, k2, t1, t2, t3"))
        #expect(bundle.cfg.contains("CONSTANT k1 = k1"))
        let plusCalBundle = try rendered.plusCalBundle()
        for configuration in [bundle.cfg, plusCalBundle.cfg] {
            #expect(configuration.contains("PROPERTY Termination"))
            #expect(configuration.contains("CHECK_DEADLOCK TRUE"))
            #expect(!configuration.contains("SYMMETRY"))
        }
        let plusCal = plusCalBundle.root.tla
        #expect(plusCal.contains("EXTENDS"))
        #expect(plusCalBundle.imports.map(\.name).contains("Util"))
        #expect(!plusCal.contains("INSTANCE"))
        #expect(plusCal.contains("InitialState =="))
        #expect(plusCal.contains("SnapshotIsolation == (\\A "))
        #expect(plusCal.contains("SnapshotIsolation_1(InitialState, Range_1(ops))"))
        #expect(plusCal.contains("Termination ==") == false)
        let initialState = try #require(plusCal.range(of: "InitialState =="))
        let copy = try #require(plusCal.range(of: "\nSnapshotIsolation_1("))
        let algorithm = try #require(plusCal.range(of: "(*--algorithm KVsnap {"))
        #expect(initialState.lowerBound < algorithm.lowerBound)
        #expect(copy.lowerBound < algorithm.lowerBound)
    }

    @Test("KVsnap generated exports retain resolved operations and all selected checks")
    func generatedExportsRetainResolvedOperations() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
        for bundle in [rendered.tlaBundle, try rendered.plusCalBundle()] {
            try bundle.validateDeclaredClosure()
            #expect(Set(bundle.imports.map(\.name)) == ["Folds", "Functions", "Util"])
            #expect(bundle.root.tla.contains("SnapshotIsolation == (\\A "))
            #expect(!bundle.root.tla.contains("resolvedFunction"))
            #expect(bundle.cfg.contains("INVARIANT SnapshotIsolation\n"))
            #expect(bundle.cfg.contains("INVARIANT TypeOK\n"))
            #expect(bundle.cfg.contains("PROPERTY Termination\n"))
            #expect(bundle.cfg.contains("CHECK_DEADLOCK TRUE\n"))
            #expect(!bundle.cfg.contains("SYMMETRY"))
        }
    }
}
