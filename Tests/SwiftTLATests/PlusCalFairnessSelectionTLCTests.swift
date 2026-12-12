import Foundation
import SwiftTLA
import SwiftTLANativeCompiler
import Testing
@testable import UpstreamParity

struct PlusCalFairnessSelectionTLCTests {
    @Test("the official PlusCal translation checks the same property under each selected fairness profile",
          .enabled(if: pinnedTLCIsInstalled))
    func checksSelectedFairnessAfterTranslation() throws {
        typealias Model = ScenarioFairnessSelectionModel
        let scenarios = try Model.Machine.validationScenarios()
        let strict = try #require(scenarios.first { $0.name == "strict" })
        let relaxed = try #require(scenarios.first { $0.name == "relaxed" })
        try #require(strict.checking.properties == [.Entered] && relaxed.checking.properties == [.Entered])
        let property = try #require(strict.formalPropertyNames[.Entered])
        try #require(relaxed.formalPropertyNames[.Entered] == property)

        let compiler = try compiledFixture(Model.self, in: "ProcessFairnessExemptionFixtures.swift")
        let strictRender = try compiler.render(validation: strict)
        let relaxedRender = try compiler.render(validation: relaxed)
        try #require(strictRender.checkNames == [property] && relaxedRender.checkNames == [property])
        let strictPlusCal = try strictRender.plusCalBundle()
        let relaxedPlusCal = try relaxedRender.plusCalBundle()
        // The companion native test already compares every initial snapshot and labeled edge.
        // Here the actual selected CFG is identical. The translated Spec carries the fairness difference.
        try #require(strictPlusCal.cfg == relaxedPlusCal.cfg)
        let directives = strictPlusCal.cfg.split(whereSeparator: \.isNewline).map(String.init)
        try #require(directives.contains("SPECIFICATION Spec") && directives.contains("CHECK_DEADLOCK FALSE"))
        try #require(directives.filter { $0.hasPrefix("PROPERTY ") } == ["PROPERTY \(property)"])

        let project = packageRoot()
        let toolRoot = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
        let toolchain = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: toolchain, javaArchive: #require(toolchain.java.archives[architecture]), toolRoot: toolRoot)
        let tools = try ResolvedTLCToolchain(toolRoot: toolRoot, projectRoot: project, pin: pin)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cases: [(name: String, rendered: RenderedSpecification, bundle: TLAModuleBundle, expected: TLCExecutionOutcome)] = [
            ("strict", strictRender, strictPlusCal, .completed),
            ("relaxed", relaxedRender, relaxedPlusCal, .livenessViolation)
        ]
        for item in cases {
            let work = directory.appendingPathComponent(item.name)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let source = work.appendingPathComponent(item.bundle.root.name + ".tla")
            try Data(item.bundle.tla.utf8).write(to: source)
            let translation = try executeProcess(executable: tools.java,
                arguments: ["-cp", tools.jar.path, "pcal.trans", "-nocfg", source.lastPathComponent],
                directory: work, timeout: 60)
            try #require(translation.status == 0, "\(translation.stdout)\n\(translation.stderr)")
            let translated = try GeneratedTLCOracle.translatorBundle(String(contentsOf: source, encoding: .utf8),
                replacingTranslationIn: item.bundle)

            let retained = work.appendingPathComponent("selected")
            let outcome = try GeneratedTLCOracle.run(bundle: translated, id: "pluscal-selection-\(item.name)",
                maximumStates: 16, timeout: 60, tools: tools, pin: pin, workRoot: work, retained: retained,
                invocation: .propertyCheck, renderedActions: item.rendered.actions, process: TLCProcessAdapter())
            let output = try String(contentsOf: retained.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8)
            try #require(outcome == item.expected, "\(item.name)\n\(output)")
            let verdict = try GeneratedTLCOracle.verdict(for: property, outcome: outcome, rendered: item.rendered, retained: retained)
            #expect(verdict == (item.expected == .completed ? .satisfied : .violated))
        }
    }
}
