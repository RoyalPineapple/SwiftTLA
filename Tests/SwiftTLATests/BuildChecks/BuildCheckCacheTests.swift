#if os(macOS) || os(Linux)
import Foundation
import SwiftTLA
import SwiftTLAMacros
import Testing
@testable import SwiftTLABuildChecks

struct BuildCheckCacheTests {
    private typealias Scenario = CacheControlCounter.Machine.ValidationScenario

    @Test("The same exact check reuses its original receipt and controlled input changes run fresh")
    func bindsInputsAndOrigin() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = fixture.cache
        let initial = try cache.run(request: request, scenario: scenario, origin: origin("initial"), inputs: fixture.inputs)
        #expect(initial.source == .fresh)
        #expect(initial.decision(policy: .strict).severity == .success)

        try Data("unrelated docs".utf8).write(to: fixture.root.appendingPathComponent("README.md"))
        let reused = try cache.run(request: request, scenario: scenario, origin: origin("reuse"), inputs: fixture.inputs)
        #expect(reused.source == .reused)
        #expect(reused.receipt == initial.receipt)
        #expect(reused.receipt.origin.runID == "initial")

        let forced = try cache.run(request: request, scenario: scenario, origin: origin("force"), inputs: fixture.inputs, fresh: true)
        #expect(forced.source == .fresh && forced.receipt.origin.runID == "force")
        #expect(forced.receipt.scope == initial.receipt.scope)
        #expect(forced.receipt.properties == initial.receipt.properties)

        try Data("helper version two".utf8).write(to: fixture.helper)
        let changed = try cache.run(request: request, scenario: scenario, origin: origin("changed helper"), inputs: fixture.inputs)
        #expect(changed.source == .fresh && changed.receipt.origin.runID == "changed helper")
        #expect(changed.receipt.scope == forced.receipt.scope)

        let changedVersion = try cache.run(request: request, scenario: scenario, origin: origin("new tool", checker: "changed"),
                                           inputs: fixture.inputs)
        #expect(changedVersion.source == .fresh)
        let uncontrolled = try cache.run(request: request, scenario: scenario, origin: origin("uncontrolled"))
        #expect(uncontrolled.source == .fresh)
        try FileManager.default.removeItem(at: fixture.helper)
        let incompleteManifest = try cache.run(request: request, scenario: scenario, origin: origin("missing input"), inputs: fixture.inputs)
        #expect(incompleteManifest.source == .fresh)

        let otherScenario = Scenario.run("narrower", checking: [.Zero], deadlock: nil)
        #expect(throws: BuildCheckError.requestMismatch) {
            try cache.run(request: request, scenario: otherScenario, origin: origin("inconsistent"), inputs: fixture.inputs)
        }
    }

    @Test("Cache revalidation rejects a truncated entry, a checksummed scope edit, and a different invocation")
    func rejectsAlteredReceipts() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = fixture.cache
        let initial = try cache.run(request: request, scenario: scenario, origin: origin("initial"), inputs: fixture.inputs)
        let population = try BuildCheckPopulation.digest(starts: scenario.initialMachines())
        #expect(initial.receipt.startingPopulationDigest == population)
        let key = try #require(cache.cacheKey(request: request, toolVersions: initial.receipt.origin.toolVersions,
                                              startingPopulation: population, inputs: fixture.inputs))
        let file = cache.entry(key)
        let original = try Data(contentsOf: file)

        try original.prefix(12).write(to: file)
        let truncated = try cache.run(request: request, scenario: scenario, origin: origin("truncated"), inputs: fixture.inputs)
        #expect(truncated.source == .fresh && truncated.receipt.origin.runID == "truncated")

        var envelope = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
        let version = try #require(envelope["version"] as? Int)
        let encoded = try #require(envelope["payload"] as? String)
        let payload = try #require(Data(base64Encoded: encoded))
        var observations = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        var scope = try #require(observations["scope"] as? [String: Any])
        scope["identity"] = NativeSearchIdentity.view.rawValue
        observations["scope"] = scope
        let altered = try JSONSerialization.data(withJSONObject: observations, options: .sortedKeys)
        envelope["payload"] = altered.base64EncodedString()
        envelope["checksum"] = BuildCheckCache.checksum(version: version, key: key, payload: altered)
        try JSONSerialization.data(withJSONObject: envelope).write(to: file)
        let projected = try cache.run(request: request, scenario: scenario, origin: origin("altered scope"), inputs: fixture.inputs)
        #expect(projected.source == .fresh && projected.receipt.origin.runID == "altered scope")
        #expect(projected.receipt.scope.identity == .fullSnapshot)

        let differentBudget = try makeRequest(for: scenario, maximumStates: 4)
        let otherKey = try #require(cache.cacheKey(request: differentBudget, toolVersions: origin("budget").toolVersions,
                                                   startingPopulation: population, inputs: fixture.inputs))
        #expect(otherKey != key)
        envelope["key"] = otherKey
        envelope["payload"] = encoded
        envelope["checksum"] = BuildCheckCache.checksum(version: version, key: otherKey, payload: payload)
        try JSONSerialization.data(withJSONObject: envelope).write(to: cache.entry(otherKey))
        let stale = try cache.run(request: differentBudget, scenario: scenario, origin: origin("stale"), inputs: fixture.inputs)
        #expect(stale.source == .fresh && stale.receipt.origin.runID == "stale")
        #expect(stale.receipt.scope.maximumStates == 4)

        let malformedStart = BuildCheckDigest.sha256(Data("different roots".utf8))
        let anotherPopulation = try #require(cache.cacheKey(request: request, toolVersions: origin("start").toolVersions,
                                                             startingPopulation: malformedStart, inputs: fixture.inputs))
        #expect(anotherPopulation != key)
        #expect(cache.cachedReceipt(key: key, request: request, toolVersions: origin("start").toolVersions,
                                    startingPopulation: malformedStart) == nil)
    }

    @Test("A stored receipt whose scope contradicts its success is not reused, even with a matching checksum")
    func rejectsContradictoryScope() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = fixture.cache
        let stored = try cache.run(request: request, scenario: scenario, origin: origin("initial"), inputs: fixture.inputs).receipt
        let population = try #require(stored.startingPopulationDigest)
        let key = try #require(cache.cacheKey(request: request, toolVersions: stored.origin.toolVersions,
                                              startingPopulation: population, inputs: fixture.inputs))
        let file = cache.entry(key)
        let original = try Data(contentsOf: file)

        func isReused(changing part: String, _ name: String, to value: Any) throws -> Bool {
            var envelope = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
            let version = try #require(envelope["version"] as? Int)
            let encoded = try #require(envelope["payload"] as? String)
            let payload = try #require(Data(base64Encoded: encoded))
            var receipt = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
            var scope = try #require(receipt["scope"] as? [String: Any])
            var traversal = try #require(scope["traversal"] as? [String: Any])
            var exclusions = try #require(traversal["exclusions"] as? [String: Any])
            switch part {
            case "traversal": traversal[name] = value
            case "exclusions": exclusions[name] = value
            default: scope[name] = value
            }
            traversal["exclusions"] = exclusions
            scope["traversal"] = traversal
            receipt["scope"] = scope
            let altered = try JSONSerialization.data(withJSONObject: receipt, options: .sortedKeys)
            envelope["payload"] = altered.base64EncodedString()
            envelope["checksum"] = BuildCheckCache.checksum(version: version, key: key, payload: altered)
            try JSONSerialization.data(withJSONObject: envelope).write(to: file)
            return cache.cachedReceipt(key: key, request: request, toolVersions: stored.origin.toolVersions,
                                       startingPopulation: population) != nil
        }

        // The control: the same edit route with an unchanged value is still a hit.
        #expect(try isReused(changing: "scope", "stop", to: "exhausted"))
        for name in ["initialStateCandidates", "successorStateCandidates", "actionCandidates", "frozenCandidates"] {
            #expect(try !isReused(changing: "exclusions", name, to: 1), "\(name)")
        }
        let traversalEdits: [(String, Any)] = [
            ("queueCapacityRejections", 1), ("dependsOnTraversal", true), ("distinctStates", 4), ("initialIdentities", 0),
            ("initialIdentities", 2), ("retainedTransitions", -1), ("identity", "view"), ("comparison", "fingerprint64"),
            ("viewOmittedSnapshots", true), ("fingerprintOmittedSnapshots", true)
        ]
        for (name, value) in traversalEdits {
            #expect(try !isReused(changing: "traversal", name, to: value), "\(name)")
        }
        let scopeEdits: [(String, Any)] = [
            ("stop", "stateLimit"), ("comparison", "fingerprint64"), ("startingSelection", "sampledCandidates"),
            ("enumeratesAllInitialStates", false), ("viewName", "Collapse"), ("viewOperator", "Collapse")
        ]
        for (name, value) in scopeEdits {
            #expect(try !isReused(changing: "scope", name, to: value), "\(name)")
        }
    }

    @Test("Concurrent writers leave one complete receipt and an interrupted temporary file cannot authorize reuse")
    func concurrentPublication() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = fixture.cache
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        let population = try BuildCheckPopulation.digest(starts: scenario.initialMachines())
        let key = try #require(cache.cacheKey(request: request, toolVersions: origin("first").toolVersions,
                                              startingPopulation: population, inputs: fixture.inputs))
        try Data("{partial".utf8).write(to: cache.directory.appendingPathComponent(".\(key).interrupted"))
        #expect(cache.cachedReceipt(key: key, request: request, toolVersions: origin("reader").toolVersions,
                                    startingPopulation: population) == nil)
        let inputs = fixture.inputs
        let first = origin("first")
        let second = origin("second")
        async let left = cache.run(request: request, scenario: scenario, origin: first, inputs: inputs, fresh: true)
        async let right = cache.run(request: request, scenario: scenario, origin: second, inputs: inputs, fresh: true)
        let pair = try await (left, right)
        #expect(pair.0.source == .fresh && pair.1.source == .fresh)
        let result = try cache.run(request: request, scenario: scenario, origin: origin("reader"), inputs: inputs)
        #expect(result.source == .reused)
        #expect(result.receipt == pair.0.receipt || result.receipt == pair.1.receipt)
    }

    @Test("A supervised result remains outside cache lookup until publication")
    func stagedPublication() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = fixture.cache
        let aborted = cache.directory.appendingPathComponent("aborted-stage")
        let interrupted = try cache.run(request: request, scenario: scenario, origin: origin("aborted"), inputs: fixture.inputs,
                                        stagingDirectory: aborted)
        let filename = try #require(interrupted.stagedEntry)
        let destination = cache.directory.appendingPathComponent(filename)
        #expect(FileManager.default.fileExists(atPath: aborted.appendingPathComponent(filename).path))
        #expect(!FileManager.default.fileExists(atPath: destination.path))

        let completed = cache.directory.appendingPathComponent("completed-stage")
        let checked = try cache.run(request: request, scenario: scenario, origin: origin("completed"), inputs: fixture.inputs,
                                    stagingDirectory: completed)
        #expect(checked.source == .fresh && checked.stagedEntry == filename)
        try FileManager.default.moveItem(at: completed.appendingPathComponent(filename), to: destination)
        let read = try cache.run(request: request, scenario: scenario, origin: origin("read"), inputs: fixture.inputs)
        #expect(read.source == .reused && read.receipt.origin.runID == "completed" && read.stagedEntry == nil)
    }

    @Test("A forced run withdraws the earlier success even when its own result is never published")
    func forcedRunWithdrawsEarlierSuccess() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = fixture.cache
        _ = try cache.run(request: request, scenario: scenario, origin: origin("earlier"), inputs: fixture.inputs)

        // The supervisor never publishes this staged entry, as after a crash, a deadline or a rejected result.
        let forced = try cache.run(request: request, scenario: scenario, origin: origin("forced"), inputs: fixture.inputs,
                                   fresh: true, stagingDirectory: fixture.root.appendingPathComponent("abandoned-stage"))
        #expect(forced.source == .fresh)
        let next = try cache.run(request: request, scenario: scenario, origin: origin("next"), inputs: fixture.inputs)
        #expect(next.source == .fresh && next.receipt.origin.runID == "next")
    }

    @Test("A forced run that stops early or has no key leaves nothing to reuse")
    func forcedRunWithoutKeyWithdraws() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let other = Scenario.run("narrower", checking: [.Zero], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = fixture.cache
        let helper = try Data(contentsOf: fixture.helper)

        func run(_ id: String, fresh: Bool = false) throws -> BuildCheckResult {
            try cache.run(request: request, scenario: scenario, origin: origin(id), inputs: fixture.inputs, fresh: fresh)
        }
        _ = try run("earlier")
        #expect(try run("control").source == .reused)
        #expect(throws: BuildCheckError.requestMismatch) {
            try cache.run(request: request, scenario: other, origin: origin("stopped"), inputs: fixture.inputs, fresh: true)
        }
        #expect(try run("after the stop").source == .fresh)
        #expect(try run("control").source == .reused)

        // Without this input there is no key. The same bytes return afterwards, so the earlier key is valid again.
        try FileManager.default.removeItem(at: fixture.helper)
        #expect(try run("no key", fresh: true).source == .fresh)
        try helper.write(to: fixture.helper)
        #expect(try run("after the missing key").source == .fresh)
    }

    @Test("A forced run that cannot read the cache directory throws, and an ordinary run does not")
    func forcedRunRequiresWithdrawal() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scenario = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let request = try makeRequest(for: scenario)
        let cache = BuildCheckCache(directory: fixture.helper)
        let ordinary = try cache.run(request: request, scenario: scenario, origin: origin("ordinary"), inputs: fixture.inputs)
        #expect(ordinary.source == .fresh)
        #expect(throws: (any Error).self) {
            try cache.run(request: request, scenario: scenario, origin: origin("forced"), inputs: fixture.inputs, fresh: true)
        }
    }

    @Test("Incomplete and violated checks always run fresh")
    func neverCachesAnIncompleteOrViolatedCheck() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cache = fixture.cache
        let bounded = Scenario.run("bounded", checking: [.Bounded], deadlock: nil)
        let limited = try makeRequest(for: bounded, maximumStates: 1)
        let violates = Scenario.run("violates", checking: [], expectingViolations: [.Zero], deadlock: nil)
        let violation = try makeRequest(for: violates)
        for id in ["one", "two"] {
            let truncated = try cache.run(request: limited, scenario: bounded, origin: origin(id), inputs: fixture.inputs)
            #expect(truncated.source == .fresh && truncated.receipt.scope.stop == .stateLimit)
            let observed = try cache.run(request: violation, scenario: violates, origin: origin(id), inputs: fixture.inputs)
            #expect(observed.source == .fresh && observed.receipt.properties["Zero"]?.observed == .violated)
        }
    }

    @Test("Starting populations use typed, canonical encodings hashed with SHA-256")
    func canonicalStartingPopulation() throws {
        #expect(BuildCheckDigest.sha256(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let token = try #require(TLAStateProjection.Token(validating: "domain"))
        func projection(_ value: TLAValue) throws -> TLAStateProjection {
            try .init(validating: [.init(token: token, value: value)])
        }
        let first = try projection(.function([.int(1): .set([.int(2), .int(3)]), .int(2): .bool(false)]))
        let second = try projection(.function([.int(2): .bool(false), .int(1): .set([.int(3), .int(2)])]))
        #expect(try BuildCheckPopulation.digest([first]) == BuildCheckPopulation.digest([second]))
        #expect(try BuildCheckPopulation.digest([first, second]) != BuildCheckPopulation.digest([first]))
        let boolean = try projection(.bool(true))
        let constant = try projection(.constant("TRUE"))
        #expect(try BuildCheckPopulation.digest([boolean]) != BuildCheckPopulation.digest([constant]))
    }

    private func origin(_ id: String, checker: String = "cache-control") -> BuildCheckOrigin {
        .init(runID: id, toolVersions: ["checker": checker])
    }

    private func makeRequest(for scenario: Scenario, maximumStates: Int = 3) throws -> BuildCheckRequest {
        try .init(name: "counter", scenario: scenario, maximumStates: maximumStates, timeoutSeconds: 30)
    }

    private struct Fixture {
        let root: URL
        let helper: URL
        let cache: BuildCheckCache
        let inputs: BuildCheckInputManifest

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            helper = root.appendingPathComponent("Helper.swift")
            try Data("helper version one".utf8).write(to: helper)
            cache = BuildCheckCache(directory: root.appendingPathComponent("cache"))
            inputs = .init(target: "cache-test", compilerFlags: ["-Onone"], files: ["model": #filePath, "helper": helper.path])
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }
}

@TLAModel
private struct CacheControlCounter {
    var value = 0

    @Action("increase") mutating func increase() {
        require(value < 2)
        value += 1
    }

    @Invariant("Bounded") var bounded: Bool { value <= 2 }
    @Invariant("Zero") var zero: Bool { value == 0 }
}
#endif
