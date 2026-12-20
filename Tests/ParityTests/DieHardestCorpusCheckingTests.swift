import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import Testing
import SwiftTLA
import UpstreamParity

@Suite(PublishedPortsScope())
struct DieHardestCorpusCheckingTests {
    @Test("Global freeze keeps the faster instance at its shortest solution while the slower finishes")
    func checksGlobalFreeze() throws {
        let scenario = try DieHardestParallelChecks.nextParallelGlobalFreeze.request
        guard case .counterexample(let result) = try scenario.check(maximumStates: 100_000) else {
            Issue.record("Global freeze must find the upstream running example's solution")
            return
        }
        #expect(result.trace.count == 7)
        #expect(result.violations == [.invariant(.NotSolved)])
        let states = result.trace.map { $0.state.state }
        #expect(states.allSatisfy { $0.s1 == 0 && $0.s2 == 0 })
        #expect(states[2].c2.values.contains(2))
        #expect(states.dropFirst(2).allSatisfy { $0.c2 == states[2].c2 })
        #expect(try #require(states.last).c1.values.contains(2))
        var machine = try DieHardestParallelModel.Machine.makeMachine(configuration: scenario.configuration)
        #expect(try machine.replay(result).state == states.last)
        for step in result.transitions {
            let successors = try machine.successors()
            machine = try #require(successors.first { $0.action == .nextParallel && $0.machine.snapshot == step.after }?.machine)
        }
        let plain = try renderCorpusValidation(DieHardestParallelChecks.nextParallel.request)
        #expect(!plain.tlaBundle.tla.contains("TLCGet("))
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.tlaBundle.tla.contains("TLCGet(\"level\")"))
        #expect(!rendered.tlaBundle.cfg.contains("CONSTRAINT"))
    }

    @Test("Global freeze filters only existing moves and first hits affect sibling branches")
    func globalFreezeGraph() throws {
        let ordinary = try DieHardestParallelChecks.nextParallel.request
        let scenario = try DieHardestParallelChecks.nextParallelGlobalFreeze.request
        let plain = try ordinary.explore(maximumStates: 1_000)
        let restricted = try scenario.explore(maximumStates: 1_000)
        let moves = plain.transitions.mapValues { Set($0.map(\.target)) }
        let filtered = restricted.transitions.mapValues { Set($0.map(\.target)) }
        #expect(moves.count == 304)
        #expect(moves.values.reduce(0) { $0 + $1.count } == 6_256)
        #expect(filtered.count == 84)
        #expect(filtered.values.reduce(0) { $0 + $1.count } == 424)
        var seen = Set(restricted.initialStates)
        var frontier = seen
        var depth = 0
        var sawUnsolvedFrozenSibling = false
        while !frontier.isEmpty {
            var next = Set<DieHardestParallelModel.Machine.Snapshot>()
            for source in frontier {
                let allowed = try #require(moves[source])
                let expected = allowed.filter {
                    (depth < 2 || $0.state.c2 == source.state.c2) && (depth < 6 || $0.state.c1 == source.state.c1)
                }
                #expect(filtered[source] == expected)
                if depth >= 2 && !source.state.c2.values.contains(2) && expected != allowed {
                    sawUnsolvedFrozenSibling = true
                }
                next.formUnion(expected)
            }
            frontier = next.subtracting(seen)
            seen.formUnion(frontier)
            depth += 1
        }
        #expect(sawUnsolvedFrozenSibling)
        #expect(seen == Set(filtered.keys))
        let report = try scenario.checkReport(maximumStates: 1_000)
        let exclusions = try #require(report.coverage.context.traversal?.exclusions)
        #expect(exclusions.frozenCandidates > 0)
        #expect(exclusions.actionCandidates == 0)
        #expect(report.description.contains("Global freeze"))
    }

    @Test("Global-freeze trace replay includes discoveries outside the reported path")
    func replaysGlobalExploration() throws {
        let scenario = try DieHardestParallelChecks.nextParallelGlobalFreeze.request
        guard case .counterexample(let result) = try scenario.check(maximumStates: 100_000) else {
            Issue.record("Expected global-freeze counterexample")
            return
        }
        let rendered = try renderCorpusValidation(scenario)
        let initial = try DieHardestParallelModel.Machine.initialMachines(configuration: scenario.configuration)
        let start = try #require(initial.first { $0.snapshot == result.trace.first?.state })
        let first = try #require(result.transitions.first)
        let action = try #require(first.action)
        let destinations = try start.successors(for: action).map(\.snapshot)
        #expect(destinations.contains(first.after))
        #expect(Set(destinations).count > 1)
        #expect(try start.replay(result).snapshot == result.trace.last?.state)
        var application = start
        #expect(throws: GeneratedMachineError.ambiguousAction) { try application.send(action) }
        #expect(application.snapshot == start.snapshot)
        do {
            _ = try result.replay(from: start)
            Issue.record("Expected public replay to refuse the ambiguous first jug move")
        } catch CounterexampleReplayError.ambiguousAction(step: 1) {}

        func data(_ states: [DieHardestParallelModel.Machine.State]) throws -> Data {
            let encoded: [[Any]] = states.enumerated().map { index, state in
                [index + 1, [
                    "c1": Dictionary(uniqueKeysWithValues: state.c1.keys.map { ($0, state.c1[$0]) }),
                    "c2": Dictionary(uniqueKeysWithValues: state.c2.keys.map { ($0, state.c2[$0]) }),
                    "s1": state.s1, "s2": state.s2
                ] as [String: Any]]
            }
            let actions: [[Any]] = encoded.indices.dropFirst().map { index in
                [encoded[index - 1], ["name": "NextParallel"], encoded[index]]
            }
            let document: [String: Any] = ["vars": ["c1", "c2", "s1", "s2"],
                "counterexample": ["state": encoded, "action": actions]]
            try #require(JSONSerialization.isValidJSONObject(document))
            return try JSONSerialization.data(withJSONObject: document)
        }
        let states = result.trace.map { $0.state.state }
        let replay = try TLCTraceParser().replayCounterexample(data(states), initialMachines: initial,
            renderedActions: rendered.actions, maximumStates: 100_000, checkingDeadlock: false,
            globalFreeze: scenario.checking.globalFreeze)
        #expect(replay.trace.steps.count == 7)
        #expect(replay.final.state == states.last)
        let fastCopy = [[0, 0], [1, 0], [1, 0], [0, 0], [0, 3], [1, 2], [1, 2]]
        let delayed = states.enumerated().map { index, state in
            DieHardestParallelModel.Machine.State(c1: state.c1,
                c2: TotalMap(["j1": fastCopy[index][0], "j2": fastCopy[index][1]]), s1: state.s1, s2: state.s2)
        }
        let ordinary = try renderCorpusValidation(DieHardestParallelChecks.nextParallel.request)
        let unrestricted = try TLCTraceParser().replayCounterexample(data(delayed), initialMachines: initial,
            renderedActions: ordinary.actions, maximumStates: 100_000, checkingDeadlock: false)
        #expect(unrestricted.final.state == delayed.last)
        #expect(throws: TLCTraceError.invalidState(3)) {
            try TLCTraceParser().replayCounterexample(data(delayed), initialMachines: initial,
                renderedActions: rendered.actions, maximumStates: 100_000, checkingDeadlock: false,
                globalFreeze: scenario.checking.globalFreeze)
        }
    }

    @Test("Evidence cannot silently replace the selected global search with unrestricted exploration")
    func requiresSelectedSearch() throws {
        let scenario = try DieHardestParallelChecks.nextParallelGlobalFreeze.request
        let ordinary = try DieHardestParallelChecks.nextParallel.request
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        #expect(throws: ExplorationError.configurationMismatch) {
            try MachineValidationEvidence.write(scenario: scenario, initialMachines: scenario.initialMachines(),
                caseID: "die-hardest-global-freeze", maximumStates: 1_000, stopOnViolation: true,
                checking: ordinary.checking, to: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("Global freeze selects the unchanged upstream operator through a local configuration harness")
    func selectsGlobalFreezeReference() throws {
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
        let declaration = try #require(manifest.cases.first { $0.id == "die-hardest-global-freeze" })
        #expect(declaration.comparisonMode == .decisiveCounterexample)
        #expect(try declaration.resolveScenario()?.name == "NextParallelGlobalFreeze")
        let root = projectURL("Verification/FiniteGraph/fixtures")
        #expect(SHA256.hex(try Data(contentsOf: root.appendingPathComponent(declaration.module))) == declaration.moduleSHA256)
        #expect(SHA256.hex(try Data(contentsOf: root.appendingPathComponent(declaration.configuration))) == declaration.cfgSHA256)
        let upstream = try Data(contentsOf: root.appendingPathComponent("die-hardest/DieHardest.tla"))
        #expect(SHA256.hex(upstream) == declaration.sourceInput?.sha256)
        let configuration = try String(contentsOf: root.appendingPathComponent(declaration.configuration), encoding: .utf8)
        #expect(configuration.contains("NEXT NextParallelGlobalFreeze"))
        #expect(!configuration.contains("CONSTRAINT"))
    }

    @Test("MCDieHardest selects decisive comparison with unchanged pinned upstream inputs")
    func preservesReferenceInputs() throws {
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
        let declaration = try #require(manifest.cases.first { $0.id == "mc-die-hardest" })
        #expect(declaration.comparisonMode == .decisiveCounterexample)
        #expect(try declaration.resolveScenario()?.name == "MCDieHardest")
        let root = projectURL("Verification/FiniteGraph/fixtures")
        let bundle = try TLCProcessRequest.declaredBundle(
            root: root.appendingPathComponent(declaration.module),
            configuration: root.appendingPathComponent(declaration.configuration),
            imports: declaration.imports.map { root.appendingPathComponent($0) },
            dependencies: declaration.dependencies.map {
                .init(importingModule: $0.importingModule, importedModule: $0.importedModule,
                    structuralPath: [declaration.id])
            })
        #expect(SHA256.hex(Data(bundle.tla.utf8)) == declaration.moduleSHA256)
        #expect(SHA256.hex(Data(bundle.cfg.utf8)) == declaration.cfgSHA256)
        #expect(Set(bundle.imports.map(\.name)) == ["DieHardest", "DieHarder", "FiniteSetsExt", "Functions", "Folds"])
        #expect(!bundle.cfg.contains("CONSTRAINT"))
        #expect(!bundle.cfg.contains("CHECK_DEADLOCK FALSE"))
    }

    @Test("MCDieHardest retains unbounded counters and finds the shortest combined solution")
    func preservesInterleavedChecking() throws {
        let scenario = try DieHardestChecks.mcDieHardest.request
        let initial = try DieHardestModel.Machine.makeMachine(configuration: scenario.configuration)
        #expect(initial.state.c1 == TotalMap(["j1": 0, "j2": 0]))
        #expect(initial.state.c2 == TotalMap(["j1": 0, "j2": 0, "j3": 0]))
        var stutteringJugs = initial
        for count in 1...100 {
            let next = try #require(try stutteringJugs.successors().first {
                $0.machine.state.c1 == initial.state.c1 && $0.machine.state.c2 == initial.state.c2
                    && $0.machine.state.s1 == count && $0.machine.state.s2 == 0
            })
            stutteringJugs = next.machine
        }
        #expect(stutteringJugs.state.s1 == 100)
        let rendered = try renderCorpusValidation(scenario)
        #expect(rendered.checkNames == ["NotSolved"])
        #expect(rendered.checksDeadlock)
        #expect(!rendered.tlaBundle.cfg.contains("CONSTRAINT"))
        guard case .counterexample(let result) = try scenario.check(maximumStates: 100_000) else {
            Issue.record("The upstream configuration must stop at NotSolved")
            return
        }
        #expect(result.trace.count == 12)
        let final = try #require(result.trace.last).state.state
        #expect(final.s1 == 6)
        #expect(final.s2 == 5)
        #expect(final.c1.values.contains(4))
        #expect(final.c2.values.contains(4))
        #expect(result.violations == [.invariant(.NotSolved)])
    }
}
