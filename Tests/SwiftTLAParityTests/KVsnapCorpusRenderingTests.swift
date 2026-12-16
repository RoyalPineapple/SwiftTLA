import Foundation
import PortRegistry
import UpstreamPorts
import Testing
@testable import SwiftTLACompiler
@testable import UpstreamParity

struct KVsnapCorpusRenderingTests {
    @Test("the source compiler rejects swapped ClientCentric parameter values")
    func rejectsSwappedModuleArguments() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let swapped = source.replacingOccurrences(of: "Keys: Self.keys, Values: Self.values",
                                                   with: "Keys: Self.values, Values: Self.keys")
        try #require(swapped != source)
        do {
            _ = try CompiledModel(source: swapped, declarationNamed: "KVsnapModel", linked: publishedPorts().linked)
            Issue.record("Swapping the key and value sets must fail at the instance binding.")
        } catch {
            #expect(String(describing: error).contains("Formal parameter 'Keys' requires"))
        }
    }

    @Test("KVsnap partitions its forward declarations and preserves imports through retranslation")
    func retranslatedModuleRetainsImportedClosure() throws {
        let rendered = try compiledFixture(KVsnapModel.self, in: "../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift").render()
        let original = try rendered.plusCalBundle()
        let lines = original.tla.split(separator: "\n")
        let algorithm = try #require(lines.firstIndex { $0.hasPrefix("(*--algorithm KVsnap {") })
        let begin = try #require(lines.firstIndex(of: "\\* BEGIN TRANSLATION"))
        let end = try #require(lines.firstIndex(of: "\\* END TRANSLATION"))
        try #require(algorithm < begin && begin < end)

        let before = try forwardDefinitions(in: lines[..<algorithm])
        let translated = try forwardDefinitions(in: lines[(begin + 1)..<end])
        let direct = try forwardDefinitions(in: rendered.tlaBundle.tla.split(separator: "\n")[...])
        #expect(Set(before.keys).isSuperset(of: ["InitialState", "SnapshotIsolation_1", "perms"]))
        #expect(Set(translated.keys) == ["sequence", "transactionValue"])
        #expect(Set(before.keys).isDisjoint(with: translated.keys))
        #expect(before.merging(translated, uniquingKeysWith: { before, _ in before }) == direct)

        let marker = "\\* BEGIN TRANSLATION\n"
        let translation = original.tla.replacingOccurrences(of: marker, with: marker + "\\* external translation\n")
        try #require(translation != original.tla)
        let result = try GeneratedTLCOracle.translatorBundle(translation, replacingTranslationIn: original)
        try result.validateDeclaredClosure()
        #expect(result.tla == translation)
        #expect(result.cfg == original.cfg)
        #expect(result.imports.map(\.name) == ["Folds", "Functions", "Util", "ClientCentric", "FunctionOperators"])
        guard case .external(let dependencies) = result.provenance else {
            Issue.record("The official translation must retain external provenance")
            return
        }
        #expect(dependencies.contains { $0.importingModule == "KVsnap" && $0.importedModule == "ClientCentric" })
        #expect(dependencies.contains { $0.importingModule == "KVsnap" && $0.importedModule == "FunctionOperators" })

        let changed = translation.replacingOccurrences(of: "INSTANCE ClientCentric", with: "INSTANCE Other")
        try #require(changed != translation)
        #expect(throws: GeneratedTLCOracle.Error.self) {
            _ = try GeneratedTLCOracle.translatorBundle(changed, replacingTranslationIn: original)
        }
    }

    private func forwardDefinitions(in lines: ArraySlice<Substring>) throws -> [Substring: Substring] {
        var definitions: [Substring: Substring] = [:]
        for declaration in lines.indices where lines[declaration].hasPrefix("RECURSIVE ") {
            // KVsnap uses ordinary operator names and underscore placeholders in its top-level signatures.
            let names = lines[declaration].dropFirst("RECURSIVE ".count).split {
                !$0.isLetter && !$0.isNumber && $0 != "_"
            }
            for name in names where name != "_" {
                let bodies = lines.indices.filter {
                    lines[$0].hasPrefix("\(name)(") || lines[$0].hasPrefix("\(name) ==")
                }
                try #require(bodies.count == 1, "Expected one definition of \(name) in the forward declaration's section.")
                let body = try #require(bodies.first)
                #expect(declaration < body, "Expected forward declaration of \(name) before its definition.")
                let duplicate = definitions.updateValue(lines[body], forKey: name)
                #expect(duplicate == nil, "Duplicate forward declaration of \(name).")
            }
        }
        return definitions
    }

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
        #expect(bundle.root.tla.contains("SymmTxId =="))
        #expect(bundle.imports.map(\.name) == ["Folds", "Functions", "Util", "ClientCentric", "FunctionOperators"])
        #expect(bundle.root.tla.contains("\nFunctionOperators == INSTANCE FunctionOperators\n"))
        #expect(bundle.root.tla.contains("\nSnapshotIsolation == SnapshotIsolation_1(InitialState({k1, k2}), FunctionOperators!range(ops))\n"))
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
        #expect(plusCalBundle.imports.map(\.name) == ["Folds", "Functions", "Util", "ClientCentric", "FunctionOperators"])
        #expect(plusCal.contains("\n\(instance)\n"))
        #expect(plusCal.contains("\nFunctionOperators == INSTANCE FunctionOperators\n"))
        #expect(plusCal.contains("InitialState(keys) =="))
        #expect(plusCal.contains("SnapshotIsolation == SnapshotIsolation_1(InitialState({k1, k2}), FunctionOperators!range(ops))"))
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
            #expect(Set(bundle.imports.map(\.name)) == ["Folds", "Functions", "Util", "ClientCentric", "FunctionOperators"])
            #expect(bundle.root.tla.contains("SnapshotIsolation == SnapshotIsolation_1(InitialState({k1, k2}), FunctionOperators!range(ops))"))
            // ClientCentric's own text is called through the instance in both modules.
            #expect(bundle.root.tla.contains("CC!SeqToSet("))
            #expect(bundle.cfg.contains("INVARIANT SnapshotIsolation\n"))
            #expect(bundle.cfg.contains("INVARIANT TypeOK\n"))
            #expect(bundle.cfg.contains("PROPERTY Termination\n"))
            #expect(bundle.cfg.contains("CHECK_DEADLOCK TRUE\n"))
            #expect(!bundle.cfg.contains("SYMMETRY"))
        }
    }
}
