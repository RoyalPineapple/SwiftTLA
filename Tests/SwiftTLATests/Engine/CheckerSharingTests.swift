import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import Testing
@testable import UpstreamParity
import SwiftTLAExport
import SwiftTLAGateCore

/// Ordinary authored declarations from the pre-topology engine. Keep these
/// independent of both the generated engines and the present Checker's rows.
@Suite(.serialized, .enabled(if: pinnedTLCIsInstalled))
struct CheckerSharingTests {
    private let fixture = packageRoot().appendingPathComponent("Tests/Fixtures/CheckerBeforeTopology")

    @Test("The pre-topology Checker can still reach a failed receipt under the original heap bound")
    func openCaller() throws {
        let names = [
            "EngineGraphs", "AdmissionRules", "FreezeRules", "ExplorationControl", "ClaimInspection", "ClaimResolution",
            "ClaimReview", "ArrivalReview", "Explore", "PathSearch", "Replay", "Checker"
        ]
        var input = Data()
        let files = try names.sorted().map { name in
            let path = name + ".swift"
            let bytes = try Data(contentsOf: fixture.appendingPathComponent(path + ".input"))
            input.append(bytes)
            return (path, try #require(String(data: bytes, encoding: .utf8)))
        }
        try #require(SHA256.hex(input) == "3d63ed35c1b473f29e056dd7a6b454d42b16b627fc5c320c898ee7c9248788a4")
        let result = Gate.check(sources: files)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Checker" })
        let exported = try model.exported()

        // Freeze the open action domains and every selected obligation, not
        // the compiler's implementation of their bodies.
        let start = try #require(exported.tla.range(of: "\nNext ==\n"))
        let rest = exported.tla[start.upperBound...]
        let end = try #require(rest.range(of: "\n\n"))
        let next = Data(rest[..<end.lowerBound].utf8)
        try #require(SHA256.hex(next) == "73678e84b08771f74e2b143ba7776f44fd4634ccc669828a700dcd98f57e0ad6")
        try #require(SHA256.hex(Data(exported.configuration.utf8)) == "c8a2bc12e394ef08a3bd3c7f74e3be95455b049683806f60dc7649f6d579fc93")

        let cfg = try String(contentsOf: fixture.appendingPathComponent("Bounded.cfg"), encoding: .utf8)
        let wrapper = try Data(contentsOf: fixture.appendingPathComponent("Bounded.tla"))
        try #require(SHA256.hex(Data(cfg.utf8)) == "00ddad319f013a2cb305a2f05bce52e79e3ec59261a76b1357e3dc4d943162df")
        try #require(SHA256.hex(wrapper) == "54213a77013abbf98e9f8a0b2e2762e0247f85c3d24cf40eac1c9f55ca7c8823")
        let checks = cfg.components(separatedBy: "\n").filter { $0.hasPrefix("INVARIANT ") }
        try #require(checks.count == 53)
        // The concurrent schedule puts the four path checks after the parent checks.
        // Keep the original TLC input and compare every obligation, including multiplicity.
        let selected = exported.configuration.components(separatedBy: "\n").filter { $0.hasPrefix("INVARIANT ") }
        try #require(checks.sorted() == selected.sorted())

        let (tools, pin) = try pinnedTLCToolchain()
        try #require(pin.jarSHA256 == "294af40cb40bf14b1abeac0b0c1963195b902043ffd4eb24045c402470bb12c2")
        // Keep the toolchain verifier and bounded launcher. This control uses the
        // stock jar alone, with the original heap, stack defaults and fingerprint.
        func run(_ name: String, _ extra: String) throws -> TLCProcessResult {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            try Data(exported.tla.utf8).write(to: root.appendingPathComponent("Checker.tla"))
            try wrapper.write(to: root.appendingPathComponent("Bounded.tla"))
            let file = name + ".cfg"
            try (cfg + extra).write(to: root.appendingPathComponent(file), atomically: true, encoding: .utf8)
            let result = try executeProcess(executable: tools.java,
                arguments: ["-Xmx768m", "-XX:+UseParallelGC", "-XX:ActiveProcessorCount=2", "-cp", tools.jar.path,
                            "tlc2.TLC", "-workers", "1", "-seed", "1", "-fp", "0", "-noGenerateSpecTE", "-config", file, "Bounded"],
                directory: root, timeout: 1_800, environment: [:])
            try pin.validateReportedTLCBanner(result.stdout + "\n" + result.stderr)
            print("Frozen Checker \(name) · status \(result.status) · \(result.stdout.suffix(600))")
            return result
        }
        print("Frozen Checker · \(exported.tla.utf8.count) bytes · 53 checks · TLC 768 MiB · workers 1 seed 1 fp 0")
        // Count syntax only for diagnostics. A new exporter can share the same
        // work under a different name. The behavioral controls are below.
        for marker in ["[stateLimit |-> [graph |->", "!.phase = \"starting\""] {
            print("Frozen Checker · \(marker) · \(exported.tla.components(separatedBy: marker).count - 1) sites")
        }
        // The extra invariant denies the finite boundary. It must fail by
        // taking that operation, not by an unrelated error or a timeout.
        let probe = try run("NoFailedReceipt", "INVARIANT NoFailedReceipt\n")
        try #require(probe.status == 12, "\(probe.stderr)\n\(probe.stdout.suffix(1200))")
        try #require(probe.stdout.contains("Error: Invariant NoFailedReceipt is violated."))
        let error = try #require(probe.stdout.range(of: "Error: The behavior up to this point is:"))
        let path = probe.stdout[error.upperBound...]
        let failure = try #require(path.range(of: "State 8: <observedBoundary("))
        try #require(path[..<failure.lowerBound].contains("State 1: <Initial predicate>"))
        try #require(path[failure.upperBound...].contains("boundaryVisit = <<1>>"))
        print("Frozen Checker · observedBoundary violated NoFailedReceipt at state 8 with boundaryVisit = <<1>>")
        let clean = try run("Bounded", "")
        try #require(clean.status == 0, "\(clean.stderr)\n\(clean.stdout.suffix(1200))")
        try #require(clean.stdout.contains("Model checking completed. No error has been found."))
        try #require(!clean.stdout.contains("Error:"))
        let census = try #require(clean.stdout.range(of: " distinct states found, 0 states left on queue.", options: .backwards))
        let distinct = clean.stdout[..<census.lowerBound].reversed().prefix { $0.isNumber }.reversed()
        try #require(Int(String(distinct)) == 1_120)
        print("Frozen Checker · 1120 distinct states, 0 queued, all 53 checks passed")
    }
}
