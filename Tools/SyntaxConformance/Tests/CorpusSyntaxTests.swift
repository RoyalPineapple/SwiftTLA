import Foundation
import PlusCalParser
import Testing
import TLAPlusParser
import TLAPlusSyntax

@Suite(.serialized)
struct CorpusSyntaxTests {
    @Test func retainedCorpusCoverage() throws {
        let root = try fixtureRoot()
        let files = try inputs(in: root)
        #expect(files.filter { $0.pathExtension == "tla" }.count == 20)
        #expect(files.filter { $0.pathExtension == "cfg" }.count == 7)
        try inspect(files, under: root, plusCalAlgorithms: [
            "pluscal/echo-mc/compiler/Echo.tla": "Echo",
            "pluscal/echo-mc/translator/Echo.tla": "Echo",
            "pluscal/hour-clock/compiler/HourClock.tla": "Clock",
            "pluscal/hour-clock/translator/HourClock.tla": "Clock",
            "pluscal/kvsnap/compiler/KVsnap.tla": "KVsnap",
            "pluscal/kvsnap/translator/KVsnap.tla": "KVsnap"
        ])
    }

    @Test(arguments: ["compiler", "translator"])
    func retainedHourClockHasOnePositionedLabeledLoop(origin: String) throws {
        let url = try fixtureRoot().appendingPathComponent("pluscal/hour-clock/\(origin)/HourClock.tla")
        let bytes = try Array(Data(contentsOf: url))
        let module = try TLAPlusParser.Parser.parse(source: bytes).requireSingleCompleteModule()
        #expect(module.name.text == "HourClock")
        #expect(module.nameToken.text == "HourClock")
        #expect(module.extendsDeclaration?.names.map(\.text) == ["Integers", "Naturals", "Sequences", "FiniteSets"])

        let document = PlusCalParser.Parser.parse(source: bytes)
        let algorithm = try document.requireSingleCompleteAlgorithm()
        let statements = try #require(algorithm.statements)
        try #require(statements.count == 1)
        guard case .labeled(let labeled)? = statements.first, case .whileLoop(let loop) = labeled.statement,
              case .ifStatement(let conditional)? = loop.statements.first else {
            Issue.record("Expected the retained clock's labeled while with an if statement")
            return
        }
        #expect(labeled.label.text == "HCnxt")
        #expect(labeled.labelToken.text == "HCnxt")
        #expect(algorithm.loop?.id == loop.id)
        guard case .with(let advance)? = conditional.thenStatements.last,
              case .with(let reset)? = conditional.elseStatements?.first,
              case .assignment(let writeAdvance)? = advance.statements.first,
              case .assignment(let writeReset)? = reset.statements.first else {
            Issue.record("Expected a captured assignment in each clock branch")
            return
        }
        #expect([writeAdvance.target.text, writeReset.target.text] == ["hr", "hr"])
        let values = [writeAdvance.value, writeReset.value].compactMap { DeclReferenceExprSyntax($0)?.baseName.text }
        #expect(values == ["__atomic_0", "__atomic_1"])
        #expect(document.syntaxTextBytes == bytes)
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["SWIFTTLA_SYNTAX_EXPORTS"] != nil)
    )
    func freshExportCoverage() throws {
        let root = try absoluteDirectory("SWIFTTLA_SYNTAX_EXPORTS")
        let cases = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ).filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
        #expect(cases.count == 186)

        let files = try inputs(in: root)
        let paths = Set(files.map(\.path))
        for scenario in cases.sorted(by: { $0.path < $1.path }) {
            let configs = files.filter {
                $0.pathExtension == "cfg" && $0.deletingLastPathComponent().path == scenario.path
            }
            #expect(configs.count == 1, "\(scenario.lastPathComponent) must have one root configuration")
            for config in configs {
                let module = config.deletingPathExtension().appendingPathExtension("tla")
                #expect(paths.contains(module.path), "Missing root module for \(config.path)")
            }
        }
        try inspect(files, under: root, emptyConfigurations: [
            "dag-consensus-blockdagtest/BlockDagTest.cfg",
            "print-values-0/PrintValues.cfg"
        ])
    }

    @Test func generatedInstanceDetectsWrongSubstitution() throws {
        let bundle = try fixtureRoot().appendingPathComponent("generated/published-hour-clock-2")
        let url = bundle.appendingPathComponent("PublishedHourClock2.tla")
        let bytes = try Array(Data(contentsOf: url))
        let module = try TLAPlusParser.Parser.parse(source: bytes).requireSingleCompleteModule()
        #expect(module.name.text == "PublishedHourClock2")
        guard case .extends(let imports)? = module.declarations.first else {
            Issue.record("Missing typed EXTENDS declaration")
            return
        }
        #expect(imports.names.map(\.text) == ["Integers", "FiniteSets", "Sequences"])
        let instance = try onlyNamedInstance(in: module)
        try #require(clockSubstitutionMatches(instance))

        let value = try #require(instance.substitutions.first?.value)
        let range = value.trimmedRange
        let offsets = range.lowerBound.utf8Offset..<range.upperBound.utf8Offset
        try #require(offsets.lowerBound >= 0 && offsets.upperBound <= bytes.count)
        try #require(bytes[offsets].elementsEqual("(hr)".utf8))
        var changed = bytes
        changed.replaceSubrange(offsets, with: "(0)".utf8)

        let mutated = try TLAPlusParser.Parser.parse(source: changed).requireSingleCompleteModule()
        let wrongInstance = try onlyNamedInstance(in: mutated)
        #expect(wrongInstance.name.text == "moduloClock")
        #expect(wrongInstance.module.text == "HourClock2")
        #expect(wrongInstance.substitutions.map(\.name.text) == ["hr"])
        #expect(wrongInstance.substitutions.first?.value.trimmedDescription == "(0)")
        #expect(!clockSubstitutionMatches(wrongInstance))

        let config = try String(contentsOf: bundle.appendingPathComponent("PublishedHourClock2.cfg"), encoding: .utf8)
        #expect(config.contains("PROPERTY HC2\n"))
        #expect(config.contains("INVARIANT __SwiftTLAEvaluationOK\n"))
        let refinement = try #require(module.operatorDeclarations.first { $0.name.text == "HC2" })
        let references = refinement.body.children(viewMode: .all).compactMap { QualifiedReferenceExprSyntax($0) }
        #expect(references.map { $0.qualifier.trimmedDescription } == ["moduloClock"])
        #expect(references.map { $0.member.text } == ["Init"])
    }

    @Test func generatedOverflowOperandsHaveTypedOrder() throws {
        let url = try fixtureRoot().appendingPathComponent("generated/published-hour-clock-2/HourClock2.tla")
        let module = try TLAPlusParser.Parser.parse(source: Array(Data(contentsOf: url))).requireSingleCompleteModule()
        let operands = try #require(module.operatorDeclarations.first { $0.name.text == "__SwiftTLAOverflowOperands0" })
        #expect(operands.body.expressionKind == .tuple)
        #expect(operands.body.operands.map(\.expressionKind) == [.parentheses, .integer])
        #expect(operands.body.operands.map(\.trimmedDescription) == ["(hr % 12)", "1"])
    }

    @Test func documentModePreservesProseOutsideAnExport() throws {
        let url = try fixtureRoot().appendingPathComponent("generated/published-hour-clock-2/PublishedHourClock2.tla")
        let bytes = Array("Conformance notes\n".utf8) + (try Array(Data(contentsOf: url)))
        let strict = TLAPlusParser.Parser.parse(source: bytes)
        #expect(strict.diagnostics.first?.code == "unexpectedBeforeModule")
        #expect(throws: ParseDiagnostic.self) { try strict.requireSingleCompleteModule() }

        let document = TLAPlusParser.Parser.parseDocument(source: bytes)
        #expect(document.diagnostics.isEmpty)
        #expect(document.modules.map(\.name.text) == ["PublishedHourClock2"])
        #expect(document.extramodularText.map(\.description) == ["Conformance notes"])
        #expect(document.syntaxTextBytes == bytes)
    }

    private func inspect(
        _ files: [URL],
        under root: URL,
        emptyConfigurations: Set<String> = [],
        plusCalAlgorithms: [String: String] = [:]
    ) throws {
        var emptyPaths = Set<String>()
        var completeAlgorithms = Set<String>()
        for url in files {
            let path = String(url.path.dropFirst(root.path.count + 1))
            let bytes = try Array(Data(contentsOf: url))
            if url.pathExtension == "cfg" {
                if bytes.isEmpty { emptyPaths.insert(path) }
                print("[syntax] \(path) cfg-control bytes=\(bytes.count)")
                continue
            }

            let expectedModule = url.deletingPathExtension().lastPathComponent
            let strict = TLAPlusParser.Parser.parse(source: bytes)
            let strictStatus: String
            do {
                let module = try strict.requireSingleCompleteModule()
                strictStatus = "complete(\(module.name.text))"
                #expect(module.name.text == expectedModule, "\(path)")
            } catch {
                strictStatus = "unsupported"
                Issue.record("\(path) strict parsing failed: \(error)")
            }
            let document = TLAPlusParser.Parser.parseDocument(source: bytes)
            let documentModules = document.modules.map(\.name.text)
            let typedDocument = document.diagnostics.isEmpty && documentModules == [expectedModule]
                && document.topLevelItems.map(\.kind) == [.module]
            let documentStatus = typedDocument ? "typed" : "recovered"
            let strictLossless = strict.syntaxTextBytes == bytes
            let documentLossless = document.syntaxTextBytes == bytes
            #expect(typedDocument, "\(path) document parse must contain only the expected typed module")
            #expect(strictLossless, "\(path) strict parser lost source bytes")
            #expect(documentLossless, "\(path) document parser lost source bytes")
            print("[syntax] \(path) strict=\(strictStatus) lossless=\(strictLossless) "
                + "strict-diagnostics=\(diagnostics(strict.diagnostics)) "
                + "document=\(documentStatus) modules=[\(documentModules.joined(separator: ","))] lossless=\(documentLossless) "
                + "opaque=\(document.extramodularText.count) document-diagnostics=\(diagnostics(document.diagnostics))")

            if let expectedAlgorithm = plusCalAlgorithms[path] {
                let document = PlusCalParser.Parser.parse(source: bytes)
                let name: String
                do {
                    let algorithm = try document.requireSingleCompleteAlgorithm()
                    name = algorithm.name.text
                    #expect(name == expectedAlgorithm, "\(path)")
                    completeAlgorithms.insert(path)
                } catch {
                    name = "-"
                    Issue.record("\(path) PlusCal parsing failed: \(error)")
                }
                let lossless = document.syntaxTextBytes == bytes
                #expect(lossless, "\(path) PlusCal parser lost source bytes")
                #expect(document.translationStatus == .unverified, "\(path) must retain its translation region")
                let dialect = document.dialect.map { String(describing: $0) } ?? "-"
                print("[syntax] \(path) pluscal-algorithm=\(name) dialect=\(dialect) "
                    + "translation=\(document.translationStatus) lossless=\(lossless) "
                    + "diagnostics=\(diagnostics(document.diagnostics))")
            }
        }
        #expect(emptyPaths.sorted() == emptyConfigurations.sorted(), "Empty CFG control paths")
        #expect(completeAlgorithms.sorted() == plusCalAlgorithms.keys.sorted(), "Complete PlusCal overlay paths")
    }

    private func diagnostics(_ issues: [ParseDiagnostic]) -> String {
        guard !issues.isEmpty else { return "none" }
        return issues.map { "\($0.code)@\($0.range.lowerBound)..<\($0.range.upperBound)" }.joined(separator: ",")
    }

    private func onlyNamedInstance(in module: ModuleSyntax) throws -> InstanceDeclSyntax {
        let instances = module.declarations.compactMap { declaration -> InstanceDeclSyntax? in
            if case .instance(let instance) = declaration { return instance }
            return nil
        }
        try #require(instances.count == 1)
        return instances[0]
    }

    private func clockSubstitutionMatches(_ instance: InstanceDeclSyntax) -> Bool {
        instance.name.text == "moduloClock"
            && instance.module.text == "HourClock2"
            && instance.substitutions.map(\.name.text) == ["hr"]
            && instance.substitutions.first?.value.expressionKind == .parentheses
            && instance.substitutions.first?.value.operands.map(\.expressionKind) == [.reference]
            && instance.substitutions.first?.value.operands.map(\.trimmedDescription) == ["hr"]
    }

    private func fixtureRoot() throws -> URL {
        try absoluteDirectory("SWIFTTLA_SYNTAX_FIXTURES")
    }

    private func absoluteDirectory(_ variable: String) throws -> URL {
        let path = try #require(ProcessInfo.processInfo.environment[variable], "Set \(variable)")
        try #require(path.hasPrefix("/"), "\(variable) must be an absolute path")
        let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey])
        try #require(values.isDirectory == true, "\(path) must be a directory")
        return directory
    }

    private func inputs(in root: URL) throws -> [URL] {
        let enumerator = try #require(FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ))
        var files: [URL] = []
        for case let file as URL in enumerator where ["tla", "cfg"].contains(file.pathExtension) {
            if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                files.append(file)
            }
        }
        return files.sorted(by: { $0.path < $1.path })
    }
}
