import PortTestScope
@testable import UpstreamPorts
import Foundation
import Testing
import SwiftTLA
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct GeneratedTLCOracleTests {
    @Test("an imported assumption failure is not an initial evaluation failure")
    func attributesInitialFailureToProbe() throws {
        let retained = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let logs = retained.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: retained) }
        let stdout = logs.appendingPathComponent("tlc.stdout.log")
        let module = "Counter__InitialFailureCheck"

        #expect(try GeneratedTLCOracle.initialFailureVerdict(
            outcome: .completed, retained: retained, module: module) == .satisfied)
        try Data("Error: Assumption line 3 of module Counter is false.\n".utf8).write(to: stdout)
        #expect(throws: GeneratedTLCOracle.Error.invalidOutcome(
            "initial failure check: unrelated assumption violation")) {
            try GeneratedTLCOracle.initialFailureVerdict(
                outcome: .assumptionViolation, retained: retained, module: module)
        }
        try Data("Error: Assumption line 3 of module \(module) is false.\n".utf8).write(to: stdout)
        #expect(try GeneratedTLCOracle.initialFailureVerdict(
            outcome: .assumptionViolation, retained: retained, module: module) == .violated)
    }

    @Test("postcondition failures are distinguished from ordinary assumption failures")
    func identifiesPostconditionVerdict() throws {
        let retained = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let logs = retained.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: retained) }
        let stdout = logs.appendingPathComponent("tlc.stdout.log")
        try Data("Error: Postcondition TraceAccepted at line 5 is false.\n".utf8)
            .write(to: stdout)
        #expect(try GeneratedTLCOracle.postconditionVerdict(name: "TraceAccepted",
            outcome: .assumptionViolation, retained: retained) == .violated)
        #expect(try GeneratedTLCOracle.postconditionVerdict(name: "TraceAccepted",
            outcome: .completed, retained: retained) == .satisfied)
        try Data("Error: Assumption A is false.\n".utf8).write(to: stdout)
        #expect(throws: GeneratedTLCOracle.Error.self) {
            try GeneratedTLCOracle.postconditionVerdict(name: "TraceAccepted",
                outcome: .assumptionViolation, retained: retained)
        }
    }

    @Test("expecting an invariant failure does not change TLC inputs or cache identity")
    func expectationsDoNotSelectOracleChecks() throws {
        let original = try #require(ConstantStateClaims.validationScenarios().first)
        var expectations = original.expectations
        expectations[.falseInvariant] = .satisfied
        let changed = ConstantStateClaims.ValidationScenario(
            name: original.name, displayName: original.displayName, configuration: original.configuration,
            checking: original.checking, checkingMode: original.checkingMode, behavior: original.behavior,
            selectedSymmetry: original.selectedSymmetry,
            selectedFairnessProfile: original.selectedFairnessProfile,
            selectedFairnessProfileName: original.selectedFairnessProfileName,
            selectedView: original.selectedView,
            selectedPostcondition: original.selectedPostcondition,
            postconditionName: original.postconditionName,
            postconditionExpectation: original.postconditionExpectation,
            expectations: expectations, deadlockExpectation: original.deadlockExpectation)
        let pin = try testReferencePin()
        let originalKey = try GeneratedTLCOracle.cacheKey(
            scenario: original, id: "constant-state-claims-0", maximumStates: 10, pin: pin)
        let changedKey = try GeneratedTLCOracle.cacheKey(
            scenario: changed, id: "constant-state-claims-0", maximumStates: 10, pin: pin)
        #expect(originalKey == changedKey)
    }

    @Test("decisive stopping changes oracle cache identity without changing model semantics")
    func decisiveModeChangesCacheIdentity() throws {
        let decisive = try #require(DieHardestModel.Machine.validationScenarios().first)
        let exhaustive = DieHardestModel.Machine.ValidationScenario(
            name: decisive.name, displayName: decisive.displayName, configuration: decisive.configuration,
            checking: decisive.checking, checkingMode: .exhaustive, behavior: decisive.behavior,
            selectedSymmetry: decisive.selectedSymmetry,
            selectedFairnessProfile: decisive.selectedFairnessProfile,
            selectedFairnessProfileName: decisive.selectedFairnessProfileName,
            selectedView: decisive.selectedView,
            selectedPostcondition: decisive.selectedPostcondition,
            postconditionName: decisive.postconditionName,
            postconditionExpectation: decisive.postconditionExpectation,
            expectations: decisive.expectations, deadlockExpectation: decisive.deadlockExpectation)
        let pin = try testReferencePin()
        let decisiveBundle = try renderCorpusValidation(decisive).tlaBundle
        let exhaustiveBundle = try renderCorpusValidation(exhaustive).tlaBundle
        #expect(decisiveBundle.tla == exhaustiveBundle.tla)
        #expect(decisiveBundle.cfg == exhaustiveBundle.cfg)
        #expect(try GeneratedTLCOracle.cacheKey(
            scenario: decisive, id: "die-hardest-0", maximumStates: 100_000, pin: pin) !=
            GeneratedTLCOracle.cacheKey(
                scenario: exhaustive, id: "die-hardest-0", maximumStates: 100_000, pin: pin))
    }

    @Test("sampled TLC evidence keys include trace count and maximum depth")
    func simulationLimitsChangeCacheIdentity() throws {
        let configured = try #require(EWD840AnimationModel.Machine.validationScenarios().first)
        let pin = try testReferencePin()
        let base = try GeneratedTLCOracle.cacheKey(
            scenario: configured, id: "ewd840-anim-0", maximumStates: 1_000_000, pin: pin)
        let moreTraces = EWD840AnimationModel.Machine.ValidationScenario(
            name: configured.name, displayName: configured.displayName,
            configuration: configured.configuration, checking: configured.checking,
            checkingMode: .simulation(traces: 101, maximumDepth: 100),
            behavior: configured.behavior, selectedSymmetry: configured.selectedSymmetry,
            selectedFairnessProfile: configured.selectedFairnessProfile,
            selectedFairnessProfileName: configured.selectedFairnessProfileName,
            selectedView: configured.selectedView,
            selectedPostcondition: configured.selectedPostcondition,
            postconditionName: configured.postconditionName,
            postconditionExpectation: configured.postconditionExpectation,
            expectations: configured.expectations, deadlockExpectation: configured.deadlockExpectation)
        let deeper = EWD840AnimationModel.Machine.ValidationScenario(
            name: configured.name, displayName: configured.displayName,
            configuration: configured.configuration, checking: configured.checking,
            checkingMode: .simulation(traces: 100, maximumDepth: 101),
            behavior: configured.behavior, selectedSymmetry: configured.selectedSymmetry,
            selectedFairnessProfile: configured.selectedFairnessProfile,
            selectedFairnessProfileName: configured.selectedFairnessProfileName,
            selectedView: configured.selectedView,
            selectedPostcondition: configured.selectedPostcondition,
            postconditionName: configured.postconditionName,
            postconditionExpectation: configured.postconditionExpectation,
            expectations: configured.expectations, deadlockExpectation: configured.deadlockExpectation)
        #expect(base != (try GeneratedTLCOracle.cacheKey(
            scenario: moreTraces, id: "ewd840-anim-0", maximumStates: 1_000_000, pin: pin)))
        #expect(base != (try GeneratedTLCOracle.cacheKey(
            scenario: deeper, id: "ewd840-anim-0", maximumStates: 1_000_000, pin: pin)))
    }

    @Test("cached TLC evidence is bound to its scenario, exploration limit, and bridge producer")
    func cacheKeyRejectsDifferentScenarioLimitOrProducer() throws {
        let selected = try #require(modelValidationScenarios().first)
        let pin = try testReferencePin()
        let changedPin = try TLCReferencePin(
            tag: pin.tag, commit: pin.commit, jarSHA256: pin.jarSHA256,
            javaDistribution: pin.javaDistribution, javaVersion: pin.javaVersion,
            javaArchiveSHA256: pin.javaArchiveSHA256, bridgeClass: pin.bridgeClass,
            bridgeSourceHashes: pin.bridgeSourceHashes.merging([
                "Tools/TLCGraphBridge/src/org/swifttla/conformance/NewProducer.java":
                    SHA256.hex(Data("new producer".utf8))
            ]) { _, replacement in replacement }, bridgeBinarySHA256: pin.bridgeBinarySHA256)
        let baseline = try GeneratedTLCOracle.cacheKey(
            scenario: selected.scenario, id: selected.id, maximumStates: 100, pin: pin)
        #expect(baseline == (try GeneratedTLCOracle.cacheKey(
            scenario: selected.scenario, id: selected.id, maximumStates: 100, pin: pin)))
        #expect(baseline != (try GeneratedTLCOracle.cacheKey(
            scenario: selected.scenario, id: selected.id, maximumStates: 101, pin: pin)))
        #expect(baseline != (try GeneratedTLCOracle.cacheKey(
            scenario: selected.scenario, id: "another-case", maximumStates: 100, pin: pin)))
        #expect(baseline != (try GeneratedTLCOracle.cacheKey(
            scenario: selected.scenario, id: selected.id, maximumStates: 100, pin: changedPin)))
    }

    @Test("oracle input identity covers configuration, imports, and check mode")
    func inputIdentityCoversCompleteBundle() throws {
        func bundle(configuration: String, imported: String) -> TLAModuleBundle {
            .external(
                root: .init(name: "Root", tla: "---- MODULE Root ----\nEXTENDS Helper\n====", cfg: configuration),
                imports: [.init(name: "Helper", tla: imported)])
        }
        let pin = try testReferencePin()
        let base = try GeneratedTLCOracle.inputIdentity(
            bundle: bundle(configuration: "CHECK_DEADLOCK TRUE", imported: "---- MODULE Helper ----\nX == 1\n===="),
            pin: pin, arguments: ["-workers", "1"])
        let changedConfiguration = try GeneratedTLCOracle.inputIdentity(
            bundle: bundle(configuration: "CHECK_DEADLOCK FALSE", imported: "---- MODULE Helper ----\nX == 1\n===="),
            pin: pin, arguments: ["-workers", "1"])
        let changedImport = try GeneratedTLCOracle.inputIdentity(
            bundle: bundle(configuration: "CHECK_DEADLOCK TRUE", imported: "---- MODULE Helper ----\nX == 2\n===="),
            pin: pin, arguments: ["-workers", "1"])
        let propertyOnly = try GeneratedTLCOracle.inputIdentity(
            bundle: bundle(configuration: "CHECK_DEADLOCK TRUE", imported: "---- MODULE Helper ----\nX == 1\n===="),
            pin: pin, arguments: ["-workers", "1"], invocation: .propertyCheck)
        let supplemental = try PinnedTLCModuleJar(
            url: URL(fileURLWithPath: "/tmp/CommunityModules.jar"),
            sha256: SHA256.hex(Data("pinned community modules".utf8)))
        let withSupplemental = try GeneratedTLCOracle.inputIdentity(
            bundle: bundle(configuration: "CHECK_DEADLOCK TRUE", imported: "---- MODULE Helper ----\nX == 1\n===="),
            pin: pin, arguments: ["-workers", "1"], supplementalJar: supplemental)
        #expect(base != changedConfiguration)
        #expect(base != changedImport)
        #expect(base != propertyOnly)
        #expect(base != withSupplemental)
    }
}
