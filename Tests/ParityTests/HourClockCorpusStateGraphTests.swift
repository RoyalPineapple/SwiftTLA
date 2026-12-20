import PortTestScope
import PortRegistry
import UpstreamPorts
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct HourClockCorpusStateGraphTests {
    @Test("original and INSTANCE-wrapped HourClock references retain pinned inputs and model-owned checks")
    func retainsIndependentConfigurations() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
        let declarations = manifest.cases.filter { $0.sourceModel.rawValue == "hour-clock" }
        let upstreamPaths = [
            "hour-clock": "HourClock/HourClock.tla",
            "ap-hour-clock": "HourClock/APHourClock.tla",
            "ap-hour-clock-composing": "Composing/APHourClock.tla",
            "ap-hour-clock-liveness": "Liveness/APHourClock.tla",
            "ap-live-hour-clock": "Liveness/APLiveHourClock.tla",
        ]
        #expect(Set(declarations.map(\.id)) == Set(upstreamPaths.keys))
        for declaration in declarations {
            let pin = try #require(declaration.sourceInput)
            let upstreamPath = try #require(upstreamPaths[declaration.id])
            #expect(pin.path == "tlaplus/Examples@e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/\(upstreamPath)")
            #expect(pin.sha256 == declaration.moduleSHA256)
            for (path, digest) in [(declaration.module, declaration.moduleSHA256),
                                   (declaration.configuration, declaration.cfgSHA256)] {
                let input = try Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/fixtures/\(path)"))
                #expect(SHA256.hex(input) == digest)
            }
            let scenario = try #require(try declaration.resolveScenario())
            let run = try NativeScenarioRun(scenario, maximumStates: 12)
            try run.validateExpectations()
            let graph = try #require(run.native.graph).graph
            #expect(graph.initialStateKeys.count == 12)
            #expect(graph.states.count == 12)
            #expect(graph.edges.count == 12)
            let rendered = try renderCorpusValidation(scenario)
            #expect(rendered.invariantNames == ["HCini"])
            #expect(rendered.checksDeadlock)
        }
        let wrapper = try #require(declarations.first { $0.id == "ap-hour-clock" })
        #expect(wrapper.imports == ["hour-clock/HourClock.tla"])
        #expect(wrapper.dependencies.map(\.importingModule) == ["APHourClock"])
        #expect(wrapper.dependencies.map(\.importedModule) == ["HourClock"])
    }

    @Test("Every hour has one tick to the next hour, twelve returns to one, and the clock never finishes")
    func ticksFromEveryHour() throws {
        let graph = try HourClockChecks.upstream.request.explore(maximumStates: 12)
        let next = [1: 2, 2: 3, 3: 4, 4: 5, 5: 6, 6: 7, 7: 8, 8: 9, 9: 10, 10: 11, 11: 12, 12: 1]
        #expect(Set(graph.initialStates.map { $0.state.hr }) == Set(next.keys))
        #expect(graph.transitions.count == 12)
        for (state, edges) in graph.transitions {
            let expected = try #require(next[state.state.hr])
            #expect(edges.map(\.action) == [.tick])
            #expect(edges.map(\.target.state.hr) == [expected])
        }
        #expect(graph.deadlockedStates.isEmpty)
    }

    @Test("HourClock generated initial-state selection rejects ambiguity and out-of-domain hours")
    func rejectsInvalidInitialSelection() throws {
        #expect(throws: GeneratedMachineError.ambiguousInitialState) { try HourClockModel.Machine.makeMachine() }
        for invalid in [0, 13] {
            #expect(throws: GeneratedMachineError.invalidInitialState) {
                try HourClockModel.Machine.makeMachine(.init(hr: invalid))
            }
        }
    }
}
