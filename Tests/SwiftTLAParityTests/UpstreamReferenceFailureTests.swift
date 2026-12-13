import Foundation
import SwiftTLA
import Testing
@testable import UpstreamParity

struct UpstreamReferenceFailureTests {
  @Test("Reference tool failures retain diagnostics without entering or reusing the reference cache",
        arguments: [false, true])
  func rejectsAbortedReferences(integerLimit: Bool) throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let cache = root.appendingPathComponent("cache")
    let stdout = integerLimit ? "Error: Overflow when computing 2147483647+1" : "Error: Arbitrary tool failure"
    let outcome: TLCExecutionOutcome = integerLimit
      ? .integerRepresentationLimit(expression: "2147483647+1", exitStatus: 255)
      : .failed(exitStatus: 255)
    let executor = RecordingTLCExecutor(results: [
      .init(status: 255, stdout: stdout, stderr: ""), .init(status: 0, stdout: "completed", stderr: "")
    ])
    let request = TLCProcessRequest(javaExecutable: root.appendingPathComponent("java"),
      jar: root.appendingPathComponent("tlc.jar"), bridgeJar: root.appendingPathComponent("bridge.jar"),
      bundle: .external(root: .init(name: "Reference", tla: "---- MODULE Reference ----\n====",
        cfg: "SPECIFICATION Spec")),
      graphEvents: root.appendingPathComponent("events.bin.gz"), traceOutput: root.appendingPathComponent("trace.json"),
      workingDirectory: root, finiteGraphCase: try fixtureCase(testReferencePin()),
      runID: UUID(), invocation: .propertyCheck)
    let process = TLCProcessAdapter(executor: executor)
    let aborted = root.appendingPathComponent("aborted")
    #expect(try UpstreamReferenceCache.run(request, process: process, retainingIn: aborted, cache: cache) == outcome)
    #expect(try fm.contentsOfDirectory(atPath: cache.path).isEmpty)
    #expect(try String(contentsOf: aborted.appendingPathComponent("logs/tlc.stdout.log"), encoding: .utf8) == stdout)

    // Produce a valid same-input cache entry, then give it the aborted process and matching file digests.
    // This exercises rejection on model outcome even when the evidence envelope is intact.
    let retry = root.appendingPathComponent("retry")
    #expect(try UpstreamReferenceCache.run(request, process: process, retainingIn: retry, cache: cache) == .completed)
    #expect(executor.requests.count == 2)
    let entry = try #require(fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first)
    let receiptURL = entry.appendingPathComponent("reference-origin.json")
    var receipt = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: receiptURL)) as? [String: Any])
    var files = try #require(receipt["files"] as? [String: String])
    for path in ["tlc-process.json", "logs/tlc.stdout.log", "logs/tlc.stderr.log"] {
      let data = try Data(contentsOf: aborted.appendingPathComponent(path))
      try data.write(to: entry.appendingPathComponent(path))
      files[path] = SHA256.hex(data)
    }
    receipt["files"] = files
    try JSONSerialization.data(withJSONObject: receipt).write(to: receiptURL)
    let reuse = root.appendingPathComponent("reuse")
    #expect(throws: UpstreamTLCParityError.invalidOutcome("failed upstream capture")) {
      _ = try UpstreamReferenceCache.run(request, process: process, retainingIn: reuse, cache: cache, requireHit: true)
    }
    #expect(!fm.fileExists(atPath: reuse.path))
    #expect(executor.requests.count == 2)
  }
}
