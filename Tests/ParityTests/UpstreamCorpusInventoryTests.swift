import PortTestScope
import Crypto
import Foundation
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct UpstreamCorpusInventoryTests {
    private struct Coverage: Decodable {
        struct Implementation: Decodable {
            let file: String
            let scenario: String
            let caseID: String
        }
        struct Evidence: Decodable {
            let sourceSHA: String
            let developerToolsVersion: String
            let runURL: String
            let artifactURL: String
            let completeGraph: Bool?
            let allPropertiesMatch: Bool?
            let completion: FiniteGraphManifest.Case.ComparisonMode?
            let completeCounterexampleMatch: Bool?
            let assumptionCompared: Bool?
            let acceptanceComplete: Bool?
            let environment: [String: String]?

            func provesConfiguration(_ mode: FiniteGraphManifest.Case.ComparisonMode) -> Bool {
                switch mode {
                case .exhaustive:
                    return (completion == nil || completion == .exhaustive)
                        && completeGraph == true && allPropertiesMatch == true
                        && completeCounterexampleMatch != true
                case .decisiveCounterexample:
                    return completion == .decisiveCounterexample
                        && completeCounterexampleMatch == true && completeGraph == false
                        && allPropertiesMatch != true
                case .simulation:
                    return completion == .simulation
                        && completeCounterexampleMatch == true && completeGraph == false
                        && allPropertiesMatch != true
                case .assumptionsOnly:
                    return completion == .assumptionsOnly
                        && assumptionCompared == true && completeGraph != true
                        && allPropertiesMatch != true && completeCounterexampleMatch != true
                }
            }

            func matches(sourceSHA: String, developerToolsVersion: String, environment: [String: String]?) -> Bool {
                self.sourceSHA == sourceSHA
                    && self.developerToolsVersion == developerToolsVersion
                    && self.environment == environment
            }
        }
        struct Configuration: Decodable {
            struct Variant: Decodable {
                let environment: [String: String]
                let status: String
                let verifiedSourceSHA: String?
                let implementations: [Implementation]
                let evidence: [Evidence]
            }
            let module: String
            let configuration: String
            let required: Bool
            let status: String
            let verifiedSourceSHA: String?
            let implementations: [Implementation]
            let evidence: [Evidence]
            let environmentVariants: [Variant]?
            let variantAuditComplete: Bool?
            let variantReason: String?
        }
        struct Module: Decodable {
            let path: String
            let reason: String
        }
        struct Family: Decodable {
            let path: String
            let modules: [Module]
            let configurations: [Configuration]
        }
        struct Criterion: Decodable {
            let id: String
            let status: String
            let evidence: [Evidence]
        }
        struct CI: Decodable {
            let hostedXcode: String
        }
        let upstreamRevision: String
        let auditedSwiftSHA: String
        let ci: CI
        let families: [Family]
        let dslCriteria: [Criterion]
    }

    private struct Inventory: Decodable {
        struct File: Decodable {
            let path: String
            let gitBlobSHA: String
        }
        struct Family: Decodable {
            let name: String
            let path: String
            let files: [File]
        }
        struct Membership: Decodable {
            let path: String
            let gitBlobSHA: String
            let section: String
            let column: String
        }
        let repository: String
        let revision: String
        let membership: Membership
        let families: [Family]
    }

    private let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Examples/Verification/UpstreamExamples")

    private func publishedInputs(for declaration: FiniteGraphManifest.Case, in fixtures: URL) throws -> (module: String, cfg: String) {
        guard declaration.id == "ewd687a-counters" else { return (declaration.module, declaration.configuration) }

        // Stock TLC needs the finite connectivity operator. Only this override may extend the published inputs.
        let module = "dijkstra-scholten/MCEWD687a.tla"
        let cfg = "dijkstra-scholten/MCEWD687a.cfg"
        try #require(declaration.imports.contains(module))
        let wrapper = try String(contentsOf: fixtures.appendingPathComponent(declaration.module), encoding: .utf8)
        let statements = wrapper.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("\\*") }.map(String.init)
        #expect(statements == [
            "---- MODULE MCEWD687aStock ----", "EXTENDS MCEWD687a",
            "MCConnected(m, n, G) == ConnectionsIn(G)[m, n]", String(repeating: "=", count: 77)
        ])
        let original = try Data(contentsOf: fixtures.appendingPathComponent(cfg))
        let executed = try Data(contentsOf: fixtures.appendingPathComponent(declaration.configuration))
        #expect(executed == original + Data("\nCONSTANT AreConnectedIn <- [Graphs] MCConnected\n".utf8))
        return (module, cfg)
    }

    @Test("coverage points at repository files that exist, except in records pinned to an earlier revision")
    func coveragePathsExist() throws {
        let root = directory.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let coverage = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("coverage.json")))
        var missing: [String] = []
        func visit(_ value: Any) {
            switch value {
            case let object as [String: Any]:
                // A record with a base revision describes files as they were at that revision.
                guard object["baseSHA"] == nil else { return }
                object.values.forEach(visit)
            case let array as [Any]:
                array.forEach(visit)
            case let path as String where (path.hasPrefix("Sources/") || path.hasPrefix("Tests/")) && path.hasSuffix(".swift"):
                let exists = [root, root.appendingPathComponent("Examples")].contains {
                    FileManager.default.fileExists(atPath: $0.appendingPathComponent(path).path)
                }
                if !exists { missing.append(path) }
            default:
                break
            }
        }
        visit(coverage)
        #expect(missing.isEmpty, "coverage.json names files that no longer exist: \(Set(missing).sorted())")
    }

    @Test("required families come from the pinned upstream TLC table, not the implementation registry")
    func preservesIndependentMembership() throws {
        let inventory = try JSONDecoder().decode(Inventory.self,
            from: Data(contentsOf: directory.appendingPathComponent("inventory.json")))
        let readme = try Data(contentsOf: directory.appendingPathComponent("README.upstream.md"))
        let blob = Data("blob \(readme.count)\0".utf8) + readme
        let digest = Insecure.SHA1.hash(data: blob).map { String(format: "%02x", $0) }.joined()
        #expect(digest == inventory.membership.gitBlobSHA)
        #expect(inventory.repository == "tlaplus/Examples")
        #expect(inventory.revision == "e49bb98b42b19f73a9b9f449e6b6563a44156406")
        #expect(inventory.membership.path == "README.md")
        #expect(inventory.membership.section == "Validated Examples Included Here")
        #expect(inventory.membership.column == "TLC Model")
        let text = try #require(String(data: readme, encoding: .utf8))
        let section = try #require(text.components(separatedBy: "## Validated Examples Included Here\n").dropFirst().first)
            .components(separatedBy: "\n## Other Examples")[0]
        var required: [String: String] = [:]
        for row in section.components(separatedBy: "\n") where row.hasPrefix("| [") {
            let cells = row.components(separatedBy: "|").dropFirst().dropLast()
                .map { $0.trimmingCharacters(in: .whitespaces) }
            try #require(cells.count == 7)
            guard cells[5] == "✔" else { continue }
            let link = cells[0].components(separatedBy: "](")
            try #require(link.count == 2)
            let path = String(link[1].dropLast())
            let name = String(link[0].dropFirst())
            #expect(required.updateValue(name, forKey: path) == nil)
        }
        #expect(required.count == 80)
        #expect(inventory.families.count == required.count)
        #expect(Set(inventory.families.map(\.path)) == Set(required.keys))
        for family in inventory.families {
            #expect(family.name == required[family.path])
        }
    }

    @Test("each family retains upstream module, configuration, and manifest blob identities")
    func preservesSourceFileInventory() throws {
        let inventory = try JSONDecoder().decode(Inventory.self,
            from: Data(contentsOf: directory.appendingPathComponent("inventory.json")))
        let files = inventory.families.flatMap(\.files)
        #expect(files.count == 748)
        #expect(files.filter { $0.path.hasSuffix(".tla") }.count == 427)
        #expect(files.filter { $0.path.hasSuffix(".cfg") }.count == 241)
        #expect(Set(files.map(\.path)).count == files.count)
        for family in inventory.families {
            #expect(family.files.contains { $0.path == family.path + "/manifest.json" })
            #expect(family.files.contains { $0.path.hasSuffix(".tla") })
            for file in family.files {
                #expect(file.path.hasPrefix(family.path + "/"))
                #expect(!file.path.components(separatedBy: "/").contains(".."))
                #expect(file.gitBlobSHA.count == 40)
                #expect(file.gitBlobSHA.allSatisfy { "0123456789abcdef".contains($0) })
            }
        }
    }

    @Test("coverage retains every required configuration and credits only retained complete evidence")
    func preservesConfigurationCoverage() throws {
        let inventory = try JSONDecoder().decode(Inventory.self,
            from: Data(contentsOf: directory.appendingPathComponent("inventory.json")))
        let coverage = try JSONDecoder().decode(Coverage.self,
            from: Data(contentsOf: directory.appendingPathComponent("coverage.json")))
        let root = directory.deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
        #expect(coverage.upstreamRevision == inventory.revision)
        #expect(coverage.families.count == inventory.families.count)
        #expect(Set(coverage.families.map(\.path)) == Set(inventory.families.map(\.path)))
        #expect(coverage.dslCriteria.map(\.id) == (1...19).map { String(format: "AC-%02d", $0) })
        let states = ["missing", "implemented", "locally checked", "hosted match"]
        func verifyEvidence(_ evidence: [Coverage.Evidence], status: String, sourceSHA: String,
            configurationMode: FiniteGraphManifest.Case.ComparisonMode? = .exhaustive,
            environment: [String: String]? = nil) {
            #expect(states.contains(status))
            if status == "locally checked" || status == "hosted match" {
                #expect(sourceSHA.count == 40 && sourceSHA.allSatisfy { "0123456789abcdef".contains($0) })
                #expect(evidence.contains {
                    $0.matches(sourceSHA: sourceSHA,
                        developerToolsVersion: coverage.ci.hostedXcode, environment: environment)
                })
            }
            if status == "hosted match" {
                #expect(evidence.contains { record in
                    record.matches(sourceSHA: sourceSHA,
                        developerToolsVersion: coverage.ci.hostedXcode, environment: environment)
                        && (configurationMode.map { record.provesConfiguration($0) } ?? (record.acceptanceComplete == true))
                        && record.runURL.hasPrefix("https://github.com/")
                        && record.artifactURL.hasPrefix("https://github.com/")
                })
            }
        }
        func comparisonMode(_ implementations: [Coverage.Implementation]) throws -> FiniteGraphManifest.Case.ComparisonMode {
            let modes = try implementations.map { implementation in
                try #require(manifest.cases.first { $0.id == implementation.caseID }).comparisonMode
            }
            let mode = modes.first ?? .exhaustive
            #expect(modes.allSatisfy { $0 == mode })
            return mode
        }
        for family in coverage.families {
            let source = try #require(inventory.families.first { $0.path == family.path })
            #expect(family.modules.count == source.files.filter { $0.path.hasSuffix(".tla") }.count)
            #expect(Set(family.modules.map(\.path)) == Set(source.files.filter { $0.path.hasSuffix(".tla") }.map(\.path)))
            #expect(family.modules.allSatisfy { !$0.reason.isEmpty })
            #expect(Set(family.configurations.map(\.configuration)) == Set(source.files.filter { $0.path.hasSuffix(".cfg") }.map(\.path)))
            #expect(Set(family.configurations.map { $0.module + "|" + $0.configuration }).count == family.configurations.count)
            for configuration in family.configurations {
                #expect(configuration.required)
                #expect(family.modules.contains { $0.path == configuration.module })
                verifyEvidence(configuration.evidence, status: configuration.status,
                    sourceSHA: configuration.verifiedSourceSHA ?? "",
                    configurationMode: try comparisonMode(configuration.implementations))
                if let variants = configuration.environmentVariants {
                    #expect(!variants.isEmpty)
                    #expect(configuration.variantReason?.isEmpty == false)
                    #expect(Set(variants.map(\.environment)).count == variants.count)
                    for variant in variants {
                        #expect(!variant.environment.isEmpty)
                        #expect(variant.environment.allSatisfy { !$0.key.isEmpty && !$0.value.isEmpty })
                        verifyEvidence(variant.evidence, status: variant.status,
                            sourceSHA: variant.verifiedSourceSHA ?? "",
                            configurationMode: try comparisonMode(variant.implementations), environment: variant.environment)
                        if variant.status != "missing" { #expect(!variant.implementations.isEmpty) }
                        let aggregateRank = try #require(states.firstIndex(of: configuration.status))
                        let variantRank = try #require(states.firstIndex(of: variant.status))
                        #expect(aggregateRank <= variantRank)
                    }
                    if configuration.status == "hosted match" {
                        #expect(configuration.variantAuditComplete == true)
                    }
                }
                if configuration.status != "missing" { #expect(!configuration.implementations.isEmpty) }
                for implementation in configuration.implementations
                    + (configuration.environmentVariants ?? []).flatMap(\.implementations) {
                    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(implementation.file).path))
                    let declaration = try #require(manifest.cases.first { $0.id == implementation.caseID })
                    #expect(declaration.scenario == implementation.scenario)
                    // A case that leaves upstream checks uncompared can't be a public match of that configuration.
                    if configuration.status == "hosted match" {
                        #expect(declaration.notCoveredChecks.isEmpty,
                            "\(configuration.configuration) leaves \(declaration.notCoveredChecks) uncompared")
                    }
                    #expect(declaration.sourceInput?.path == "tlaplus/Examples@\(inventory.revision)/\(configuration.module)")
                    let fixtures = root.appendingPathComponent("Verification/FiniteGraph/fixtures")
                    let published = try publishedInputs(for: declaration, in: fixtures)
                    for (upstream, fixture) in [(configuration.module, published.module), (configuration.configuration, published.cfg)] {
                        let pin = try #require(source.files.first { $0.path == upstream })
                        let data = try Data(contentsOf: fixtures.appendingPathComponent(fixture))
                        let blob = Data("blob \(data.count)\0".utf8) + data
                        let digest = Insecure.SHA1.hash(data: blob).map { String(format: "%02x", $0) }.joined()
                        #expect(digest == pin.gitBlobSHA, "\(fixture) must match pinned \(upstream)")
                    }
                }
            }
        }
        for criterion in coverage.dslCriteria {
            verifyEvidence(criterion.evidence, status: criterion.status,
                sourceSHA: coverage.auditedSwiftSHA, configurationMode: nil)
        }
        let graphHarness = try #require(coverage.families.flatMap(\.configurations).first {
            $0.configuration == "specifications/TLC/TestGraphs.cfg"
        })
        let selectableGraphs = (1...13).map(String.init) + ["1a", "DH"]
        let documentedBindings = selectableGraphs.flatMap { graph in
            (1...3).map { workers in ["GRAPH": graph, "K": String(workers)] }
        }
        let variants = try #require(graphHarness.environmentVariants)
        #expect(Set(documentedBindings).isSubset(of: Set(variants.map(\.environment))))
        let reachabilityHarness = try #require(coverage.families.flatMap(\.configurations).first {
            $0.configuration == "specifications/TLC/TestMCReachability.cfg"
        })
        let reachabilityVariants = try #require(reachabilityHarness.environmentVariants)
        #expect(Set(selectableGraphs.map { ["GRAPH": $0] })
            .isSubset(of: Set(reachabilityVariants.map(\.environment))))
    }

    @Test("configuration evidence belongs to one exact source, toolchain, and environment binding")
    func rejectsEvidenceFromDifferentBindings() {
        let environment = ["GRAPH": "1a", "K": "2"]
        let evidence = Coverage.Evidence(sourceSHA: "source", developerToolsVersion: "16.4",
            runURL: "", artifactURL: "", completeGraph: true, allPropertiesMatch: true,
            completion: nil, completeCounterexampleMatch: nil,
            assumptionCompared: nil, acceptanceComplete: nil, environment: environment)
        #expect(evidence.matches(sourceSHA: "source", developerToolsVersion: "16.4", environment: environment))
        #expect(!evidence.matches(sourceSHA: "other", developerToolsVersion: "16.4", environment: environment))
        #expect(!evidence.matches(sourceSHA: "source", developerToolsVersion: "16.3", environment: environment))
        let otherBindings: [[String: String]?] = [
            nil, [:], ["GRAPH": "1a"], ["GRAPH": "1a", "K": "1"],
            ["GRAPH": "DH", "K": "2"], ["GRAPH": "1a", "K": "2", "EXTRA": "1"]
        ]
        for binding in otherBindings {
            #expect(!evidence.matches(sourceSHA: "source", developerToolsVersion: "16.4", environment: binding))
        }
    }

    @Test("decisive evidence cannot substitute for graph completion or claim all properties")
    func distinguishesCompletionEvidence() {
        func evidence(completion: FiniteGraphManifest.Case.ComparisonMode? = .decisiveCounterexample,
            completeGraph: Bool? = false, allPropertiesMatch: Bool? = nil,
            completeCounterexampleMatch: Bool? = true) -> Coverage.Evidence {
            Coverage.Evidence(sourceSHA: "source", developerToolsVersion: "16.4",
                runURL: "", artifactURL: "", completeGraph: completeGraph,
                allPropertiesMatch: allPropertiesMatch, completion: completion,
                completeCounterexampleMatch: completeCounterexampleMatch,
                assumptionCompared: nil, acceptanceComplete: nil, environment: nil)
        }
        let decisive = evidence()
        #expect(decisive.provesConfiguration(.decisiveCounterexample))
        #expect(!decisive.provesConfiguration(.exhaustive))
        let exhaustive = evidence(completion: .exhaustive, completeGraph: true,
            allPropertiesMatch: true, completeCounterexampleMatch: nil)
        #expect(exhaustive.provesConfiguration(.exhaustive))
        #expect(!exhaustive.provesConfiguration(.decisiveCounterexample))
        for invalid in [evidence(completion: nil), evidence(completion: .exhaustive),
            evidence(completeGraph: true), evidence(completeGraph: nil),
            evidence(allPropertiesMatch: true), evidence(completeCounterexampleMatch: false),
            evidence(completeCounterexampleMatch: nil)] {
            #expect(!invalid.provesConfiguration(.decisiveCounterexample))
        }
        #expect(!evidence(completeGraph: true, allPropertiesMatch: true).provesConfiguration(.exhaustive))
    }

    @Test("assumption evidence cannot be credited as a graph or counterexample")
    func distinguishesAssumptionEvidence() {
        let evidence = Coverage.Evidence(sourceSHA: "source", developerToolsVersion: "16.4",
            runURL: "", artifactURL: "", completeGraph: false, allPropertiesMatch: nil,
            completion: .assumptionsOnly, completeCounterexampleMatch: nil,
            assumptionCompared: true, acceptanceComplete: nil, environment: nil)
        #expect(evidence.provesConfiguration(.assumptionsOnly))
        #expect(!evidence.provesConfiguration(.exhaustive))
        #expect(!evidence.provesConfiguration(.decisiveCounterexample))
    }

    @Test("sampled failure evidence never counts as complete graph parity")
    func distinguishesSampledEvidence() {
        let evidence = Coverage.Evidence(sourceSHA: "source", developerToolsVersion: "16.4",
            runURL: "", artifactURL: "", completeGraph: false, allPropertiesMatch: nil,
            completion: .simulation, completeCounterexampleMatch: true,
            assumptionCompared: nil, acceptanceComplete: nil, environment: nil)
        #expect(evidence.provesConfiguration(.simulation))
        #expect(!evidence.provesConfiguration(.exhaustive))
        #expect(!evidence.provesConfiguration(.decisiveCounterexample))
        let claimedGraph = Coverage.Evidence(sourceSHA: "source", developerToolsVersion: "16.4",
            runURL: "", artifactURL: "", completeGraph: true, allPropertiesMatch: true,
            completion: .simulation, completeCounterexampleMatch: true,
            assumptionCompared: nil, acceptanceComplete: nil, environment: nil)
        #expect(!claimedGraph.provesConfiguration(.simulation))
    }
}
