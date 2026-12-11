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
        // ClientCentric operators whose text is the typed copy's are called through the instance; those that
        // reach Folds or Functions (CommunityModules names) stay typed copies under suffixed names.
        let instance = "CC == INSTANCE ClientCentric WITH Keys <- {k1, k2}, Values <- {NoVal, t1, t2, t3}"
        #expect(bundle.root.tla.contains("\n\(instance)\n"))
        #expect(bundle.root.tla.contains("CC!SeqToSet(CC!executionStates(execution))"))
        #expect(bundle.imports.map(\.name) == ["Folds", "Functions", "Util", "ClientCentric"])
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
        #expect(plusCal.contains("\n\(instance)\n"))
        #expect(plusCalBundle.imports.map(\.name).contains("ClientCentric"))
        #expect(plusCal.contains("InitialState =="))
        #expect(plusCal.contains("SnapshotIsolation == (\\A "))
        #expect(plusCal.contains("SnapshotIsolation_1(InitialState, Range_1(ops))"))
        #expect(plusCal.contains("Termination ==") == false)
        let initialState = try #require(plusCal.range(of: "InitialState =="))
        let copy = try #require(plusCal.range(of: "\nSnapshotIsolation_1("))
        let instanceLine = try #require(plusCal.range(of: "\n\(instance)\n"))
        #expect(instanceLine.lowerBound < copy.lowerBound)
        let algorithm = try #require(plusCal.range(of: "(*--algorithm KVsnap {"))
        #expect(initialState.lowerBound < algorithm.lowerBound)
        #expect(copy.lowerBound < algorithm.lowerBound)
    }

    @Test("KVsnap generated exports retain resolved operations and all selected checks")
    func generatedExportsRetainResolvedOperations() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
        for bundle in [rendered.tlaBundle, try rendered.plusCalBundle()] {
            try bundle.validateDeclaredClosure()
            #expect(Set(bundle.imports.map(\.name)) == ["Folds", "Functions", "Util", "ClientCentric"])
            #expect(bundle.root.tla.contains("SnapshotIsolation == (\\A "))
            // ClientCentric's own text is called through the instance in both modules. (LAMBDA arguments keep
            // generated names until higher-order operators are exported as written.)
            #expect(bundle.root.tla.contains("CC!SeqToSet("))
            #expect(bundle.cfg.contains("INVARIANT SnapshotIsolation\n"))
            #expect(bundle.cfg.contains("INVARIANT TypeOK\n"))
            #expect(bundle.cfg.contains("PROPERTY Termination\n"))
            #expect(bundle.cfg.contains("CHECK_DEADLOCK TRUE\n"))
            #expect(!bundle.cfg.contains("SYMMETRY"))
        }
    }
}
