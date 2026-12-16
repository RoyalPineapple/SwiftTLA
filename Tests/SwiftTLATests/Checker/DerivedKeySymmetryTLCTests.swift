import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

private typealias Value = SwiftTLA.ModelValue

/// The pinned TLC, run with the symmetry the export derives from a model's key type parameter, finds a
/// reduced graph whose representatives and quotient transitions match the unreduced generated machine's
/// graph under the derived permutations. A count of orbits alone would not show this: an unsound group
/// can also match its own count.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct DerivedKeySymmetryTLCTests {
    private static let permutationLimit = 5_040

    /// Runs TLC unreduced and reduced on the scenario's export and compares the reduced orbits with the
    /// generated machine's graph.
    private static func compareWithTLC<Machine: StateMachine>(
        id: String, initial: [Machine], rendered: RenderedSpecification
    ) throws -> SymmetryOrbitComparisonResult {
        let classes = try #require(try declaredKeySymmetryClasses(rendered.tlaBundle), "\(rendered.tlaBundle.cfg)")
        let keys = try #require(rendered.tlaBundle.cfg.split(separator: "\n").first { $0.hasPrefix("CONSTANT Key = {") })
        let domain = keys.dropFirst("CONSTANT Key = {".count).dropLast().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // The transpositions of each class's first key with each other key generate the derived group.
        var generators = [try SymmetryPermutation(constantMapping: Dictionary(uniqueKeysWithValues: domain.map { ($0, $0) }))]
        for members in classes {
            for other in members.dropFirst() {
                var mapping = Dictionary(uniqueKeysWithValues: domain.map { ($0, $0) })
                mapping[members[0]] = other
                mapping[other] = members[0]
                generators.append(try SymmetryPermutation(constantMapping: mapping))
            }
        }
        let graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 100_000,
            checking: .init(properties: [], checkDeadlock: true))
        let native = try NativeModelRun(graph, rendered: rendered, checkingDeadlock: true)

        let project = packageRoot()
        let toolRoot = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"]))
        let lock = try JSONDecoder().decode(PinnedTLCToolchain.self, from: Data(contentsOf:
            project.appendingPathComponent("Verification/FiniteGraph/toolchain.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let pin = try referencePin(from: lock, javaArchive: #require(lock.java.archives[architecture]), toolRoot: toolRoot)
        let evidence = project.appendingPathComponent(".build/derived-key-symmetry/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: evidence) }
        return try TemporalSymmetryCheck().compareSymmetryWithTLC(
            caseID: id, native: native, generators: generators,
            rawExploration: .init(maximumStateLimit: 100_000, symmetryReduction: .disabled),
            reducedExploration: .init(maximumStateLimit: 100_000,
                symmetryReduction: .enabled(maximumPermutationCount: permutationLimit)),
            toolRoot: toolRoot, referencePin: pin, projectRoot: project,
            evidenceRoot: evidence)
    }

    @Test("TLC's reduced KeyedVisit graph is the quotient of the generated machine's graph by Permutations(Key)",
          .enabled(if: pinnedTLCIsInstalled))
    func keyedVisitOrbitsMatch() throws {
        let configuration = KeyedVisit<Value>.Configuration(keys: Set(Value.first(4)))
        let scenario = KeyedVisit<Value>.Machine.ValidationScenario.run(
            "orbits", configuration: configuration, checking: [], deadlock: .violated)
        let rendered = try CompiledModel(fixtureContentsOf: keyTypeParameterFixtures, declarationNamed: "KeyedVisit")
            .render(validation: scenario)
        let result = try Self.compareWithTLC(id: "derived-keyed-visit",
            initial: KeyedVisit<Value>.Machine.initialMachines(configuration: configuration), rendered: rendered)
        guard case .exact(let comparison) = result else {
            Issue.record("\(result)")
            return
        }
        // Over four keys the 65 states are the sequences of distinct keys; their orbits are their lengths.
        #expect(comparison.orbits.count == 5)
    }

    @Test("TLC's reduced graph of a model with a distinguished key is the quotient by the derived classes",
          .enabled(if: pinnedTLCIsInstalled))
    func rootedVisitOrbitsMatch() throws {
        let keys = Value.first(4)
        let configuration = RootedVisit<Value>.Configuration(keys: Set(keys), first: keys[0])
        let scenario = RootedVisit<Value>.Machine.ValidationScenario.run(
            "orbits", configuration: configuration, checking: [], deadlock: .violated)
        let rendered = try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "RootedVisit")
            .render(validation: scenario)
        let result = try Self.compareWithTLC(id: "derived-rooted-visit",
            initial: RootedVisit<Value>.Machine.initialMachines(configuration: configuration), rendered: rendered)
        guard case .exact = result else {
            Issue.record("\(result)")
            return
        }
    }

    @Test("TLC reduces each fixed root over the same three-key domain separately",
          .enabled(if: pinnedTLCIsInstalled), arguments: [0, 1])
    func comparesEachRootSeparately(index: Int) throws {
        let keys = Value.first(3)
        let first = keys[index]
        let configuration = RootedVisit<Value>.Configuration(keys: Set(keys), first: first)
        let scenario = RootedVisit<Value>.Machine.ValidationScenario.run(
            "rooted-\(first)", configuration: configuration, checking: [], deadlock: .violated)
        let rendered = try CompiledModel(contentsOf: derivedKeySymmetryFixtures, declarationNamed: "RootedVisit")
            .render(validation: scenario)
        let result = try Self.compareWithTLC(id: "derived-rooted-\(first)",
            initial: scenario.initialMachines(), rendered: rendered)
        guard case .exact(let comparison) = result else {
            Issue.record("\(first): \(result)")
            return
        }
        // Empty and root-only histories are fixed. The two leaves and their two parents are paired.
        #expect(comparison.orbits.map(\.members.count).sorted() == [1, 1, 2, 2])
    }
}
