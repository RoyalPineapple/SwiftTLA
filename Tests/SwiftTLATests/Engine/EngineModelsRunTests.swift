import Foundation
import Testing

/// Every engine model is code that runs: the product builds or runs its machine, or holds it as a member of a
/// model whose machine runs. A model the product only borrows helpers from, or never touches, is listed below
/// with the step of the engine map that puts it to work or deletes it. The list may only shrink.
@Suite("Every engine model runs in the product")
struct EngineModelsRunTests {
    /// Today's models that do not run, and why. Remove a line when its model runs or is deleted.
    static let notRunningYet: [String: String] = [
        // Helpers only: the hand-written runtime calls their functions, never their machine.
        "AdmissionPolicy": "helpers only; becomes plain functions in the checker model",
        "OutcomeDispatch": "helpers only; becomes plain functions in the runtime model",
        "ChoiceEnumeration": "helpers only; becomes the runtime's choice picker (map step 5)",
        "CheckVerdict": "helpers only; becomes plain functions in the checker model",
        "ExactExplorationVerdict": "helpers only; becomes plain functions in the checker model",
        "FiniteDomainOperations": "helpers only; becomes plain functions in the runtime model",
        "GlobalFreezePolicy": "helpers only, comparison tool; becomes a plain function",
        "LiveExecution": "helpers only; becomes plain functions in the runtime model",
        "OrderedSelection": "helpers only; becomes a plain function in the runtime model",
        "Scheduler": "the composed runtime's turn order; the Driver runs it (runtime design, after generics land)",
        "SystemScheduling": "helpers only; becomes the runtime's scheduler (map step 3)",
        "TemporalEvidence": "helpers only; becomes plain functions in the checker model",
        "WitnessSelection": "helpers only; becomes plain functions in the checker model",
        "TemporalPolicy": "helpers only; becomes plain functions in the checker model",
        "CandidateIndex": "helpers only; becomes part of the seen table",
        // Nothing in the product runs them yet.
        "PublicActionVerdict": "tests only; to be deleted",
        "FairGroupSearch": "replaces the liveness loop (map step 7)",
        "TarjanSplitter": "FairGroupSearch member (map step 7)",
        "GroupJudge": "FairGroupSearch member (map step 7)",
        "LevelCompletion": "parallel workers (map step 11)",
        "CallRouting": "composition fixture; moves to the tests (map step 1)",
        "CallSlot": "composition fixture; moves to the tests (map step 1)",
    ]

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func swiftFiles(in folder: String) -> [URL] {
        let directory = root.appendingPathComponent(folder)
        let found = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects ?? []
        return found.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    /// The models: each top-level file of Sources/EngineModels that declares a `@TLAModel`.
    static func models() throws -> [String: String] {
        let files = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Sources/EngineModels"), includingPropertiesForKeys: nil)
        var models: [String: String] = [:]
        for file in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            if source.contains("@TLAModel") { models[file.deletingPathExtension().lastPathComponent] = source }
        }
        return models
    }

    /// The product's own code: every source outside the engine models and their generated copies.
    static func productSource() throws -> String {
        try swiftFiles(in: "Sources").filter { file in
            !file.path.contains("/Sources/EngineModels/") && !file.path.contains("/Sources/SwiftTLA/Engine/")
        }.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    @Test("Each engine model runs, or is listed with the step that puts it to work")
    func everyModelRuns() throws {
        let models = try Self.models()
        let product = try Self.productSource()
        func runsDirectly(_ name: String) -> Bool {
            product.range(of: "\\b\(name)\\.(Machine|run\\()", options: .regularExpression) != nil
        }
        var running = Set(models.keys.filter(runsDirectly))
        // A member of a running model runs with it.
        var grew = true
        while grew {
            grew = false
            for (name, source) in models where running.contains(name) {
                for member in models.keys where !running.contains(member)
                    && source.range(of: "@Owned[^\\n]*[:=]\\s*\(member)\\b", options: .regularExpression) != nil {
                    running.insert(member)
                    grew = true
                }
            }
        }
        let notRunning = Set(models.keys).subtracting(running)
        let unlisted = notRunning.subtracting(Self.notRunningYet.keys)
        #expect(unlisted.isEmpty, "These engine models do not run in the product: \(unlisted.sorted()). Make the product run them, or delete them.")
        let stale = Set(Self.notRunningYet.keys).subtracting(notRunning)
        #expect(stale.isEmpty, "These models now run or are gone; remove them from the list: \(stale.sorted())")
    }
}
