import Foundation
import SwiftTLA

/// Local reuse of successful, exact build checks. The host should pass inputs only for checks it can run deterministically.
public struct BuildCheckCache: Sendable {
    let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// A supervisor can supply a private staging directory and publish only after the host exits successfully.
    /// `fresh` first withdraws every entry in the directory. The run throws if it cannot.
    @available(iOS, unavailable, message: "Run build checks in a separate host executable.")
    public func run<Scenario: ModelValidationScenario>(
        request: BuildCheckRequest, scenario: Scenario, origin: BuildCheckOrigin,
        inputs: BuildCheckInputManifest? = nil, fresh: Bool = false, stagingDirectory: URL? = nil
    ) throws -> BuildCheckResult where Scenario.Machine: PublicDispatchMachine {
        // A forced run challenges earlier successes. Its key can be unavailable, and it can stop at any later point.
        // So withdraw all entries first, without a key.
        if fresh { try withdrawEntries() }
        try Task.checkCancellation()
        // Check the invocation before lookup. Even a valid receipt for the supplied request cannot authorize another scenario.
        try request.validate(scenario: scenario)
        guard origin.isValid else { throw BuildCheckError.invalidOrigin }
        let population: String? = if inputs != nil, Scenario.self is any _GeneratedBuildCheckScenario.Type,
                                     request.stateComparison == .exact, request.hasStableCacheInputs {
            // Two increments overflow from Int.max − 1 and succeed from zero. Bind reuse to the actual starts.
            // [Compiler invariants](../SwiftTLACompiler/README.md#cache-identity)
            try? BuildCheckPopulation.digest(starts: scenario.initialMachines())
        } else {
            nil
        }
        let key = population.flatMap {
            cacheKey(request: request, toolVersions: origin.toolVersions, startingPopulation: $0, inputs: inputs)
        }
        if !fresh, let key, let population,
           let receipt = cachedReceipt(key: key, request: request, toolVersions: origin.toolVersions, startingPopulation: population) {
            try Task.checkCancellation()
            return .init(receipt: receipt, source: .reused, stagedEntry: nil)
        }

        try Task.checkCancellation()
        let receipt = try BuildCheck.run(request: request, scenario: scenario, origin: origin).receipt
        try Task.checkCancellation()
        var stagedEntry: String?
        if let key, receipt.matchesCache(request: request, toolVersions: origin.toolVersions),
           let checkedStarts = receipt.startingPopulationDigest,
           key == cacheKey(request: request, toolVersions: origin.toolVersions, startingPopulation: checkedStarts, inputs: inputs) {
            // A linked input change during a real check invalidates the key captured before the check.
            try Task.checkCancellation()
            if let stagingDirectory {
                if stagingDirectory.resolvingSymlinksInPath() != directory.resolvingSymlinksInPath() {
                    stagedEntry = try? store(receipt, for: key, in: stagingDirectory)
                }
            } else {
                _ = try? store(receipt, for: key, in: directory)
            }
        }
        return .init(receipt: receipt, source: .fresh, stagedEntry: stagedEntry)
    }

    func cacheKey(
        request: BuildCheckRequest, toolVersions: [String: String], startingPopulation: String, inputs: BuildCheckInputManifest?
    ) -> String? {
        guard directory.isFileURL, let inputs, request.stateComparison == .exact, request.hasStableCacheInputs,
              !toolVersions.isEmpty, toolVersions.allSatisfy({ !$0.key.isEmpty && !$0.value.isEmpty }) else { return nil }
        do {
            let captured = try CapturedBuildCheckInputs.capture(inputs)
            let key = Key(version: Self.version, request: request, toolVersions: toolVersions,
                startingPopulation: startingPopulation, inputs: captured)
            return BuildCheckDigest.sha256(try BuildCheckDigest.encode(key))
        } catch {
            return nil
        }
    }

    func entry(_ key: String) -> URL { directory.appendingPathComponent("\(key).json") }

    func cachedReceipt(
        key: String, request: BuildCheckRequest, toolVersions: [String: String], startingPopulation: String
    ) -> BuildCheckReceipt? {
        do {
            let data = try Data(contentsOf: entry(key))
            let decoder = JSONDecoder()
            let envelope = try decoder.decode(Envelope.self, from: data)
            guard envelope.version == Self.version, envelope.key == key,
                  Self.checksum(version: envelope.version, key: key, payload: envelope.payload) == envelope.checksum else { return nil }
            let receipt = try decoder.decode(BuildCheckReceipt.self, from: envelope.payload)
            guard receipt.startingPopulationDigest == startingPopulation,
                  receipt.matchesCache(request: request, toolVersions: toolVersions) else { return nil }
            return receipt
        } catch {
            return nil
        }
    }

    private func withdrawEntries() throws {
        let files = FileManager.default
        guard files.fileExists(atPath: directory.path) else { return }
        for file in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let key = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "json", key.count == 64, key.allSatisfy(\.isHexDigit) else { continue }
            do {
                try files.removeItem(at: file)
            } catch where !files.fileExists(atPath: file.path) {
                // Another forced run withdrew it.
            }
        }
    }

    private func store(_ receipt: BuildCheckReceipt, for key: String, in destination: URL) throws -> String {
        let payload = try BuildCheckDigest.encode(receipt)
        let checksum = Self.checksum(version: Self.version, key: key, payload: payload)
        let envelope = Envelope(version: Self.version, key: key, payload: payload, checksum: checksum)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let name = entry(key).lastPathComponent
        // Each writer's temporary file is private to its operation. Readers see either complete version at the destination.
        try BuildCheckDigest.encode(envelope).write(to: destination.appendingPathComponent(name), options: .atomic)
        return name
    }

    static func checksum(version: Int, key: String, payload: Data) -> String {
        BuildCheckDigest.sha256(Data("\(version)\n\(key)\n".utf8) + payload)
    }

    private static let version = 1

    private struct Key: Encodable {
        let version: Int
        let request: BuildCheckRequest
        let toolVersions: [String: String]
        let startingPopulation: String
        let inputs: CapturedBuildCheckInputs
    }

    private struct Envelope: Codable {
        let version: Int
        let key: String
        let payload: Data
        let checksum: String
    }
}
