import Foundation
import Observation
import SwiftTLA
import SwiftUI

@main
struct DraftSaveDemoApp: App {
    var body: some Scene {
        WindowGroup { DraftSaveDemo() }
    }
}

@MainActor
@Observable
private final class DemoTransport {
    private(set) var pending: [DraftSaveRequest] = []
    private var journal: Data?

    func open() throws -> DraftSaveClient {
        try DraftSaveClient(restoring: journal, persist: { self.journal = $0 }, issue: { self.pending.append($0) })
    }

    func remove(_ request: DraftSaveRequest) {
        pending.removeAll { $0 == request }
    }
}

@MainActor
private struct DraftSaveDemo: View {
    @State private var transport = DemoTransport()
    @State private var editor: DraftSaveClient?
    @State private var checkResult = ""
    @State private var error = ""
    @State private var checking = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Check the save badge") {
                    Button("Find and replay the defect") { check(repaired: false) }
                        .disabled(checking)
                    Button("Check the repair") { check(repaired: true) }
                        .disabled(checking)
                    if checking { ProgressView() }
                    if !checkResult.isEmpty { Text(checkResult).textSelection(.enabled) }
                }

                Section("Try the repaired editor") {
                    if let editor {
                        LabeledContent("Revision", value: "\(editor.state.revision)")
                        LabeledContent("Saved revision", value: "\(editor.state.savedRevision)")
                        Text(editor.state.looksSaved ? "Saved" : "Unsaved edits")
                        Button("Edit") { send(.edit, to: editor) }
                        Button("Save") { send(.save, to: editor) }
                        ForEach(transport.pending, id: \.self) { request in
                            switch request {
                            case .write(let id, let revision):
                                Button("Acknowledge revision \(revision) · request \(id)") {
                                    if send(.completed(request: id), to: editor) { transport.remove(request) }
                                }
                            }
                        }
                    } else {
                        Button("Open draft") {
                            do { editor = try transport.open() } catch { self.error = String(describing: error) }
                        }
                    }
                    if !error.isEmpty { Text(error) }
                }
            }
            .navigationTitle("Draft Save")
        }
    }

    @discardableResult
    private func send(_ event: DraftSaveClient.Event, to editor: DraftSaveClient) -> Bool {
        do {
            try editor.handle(event)
            error = ""
            return true
        } catch {
            self.error = String(describing: error)
            return false
        }
    }

    private func check(repaired: Bool) {
        checking = true
        checkResult = ""
        Task {
            defer { checking = false }
            do {
                checkResult = try await Task.detached { try Self.exercise(repaired: repaired) }.value
            } catch {
                checkResult = "Check failed. \(error)"
            }
        }
    }

    private nonisolated static func exercise(repaired: Bool) throws -> String {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: !repaired))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
        let scope = report.coverage.oneLineSummary
        if !repaired, case .counterexample(let witness) = report.outcome {
            let replay = try witness.replay(from: start)
            let steps = witness.trace.compactMap(\.action).map { String(describing: $0) }.joined(separator: " → ")
            return "\(scope)\n\(steps)\nPublic replay reached revision \(replay.machine.state.revision)"
                + " with saved revision \(replay.machine.state.savedRevision)."
        }
        if repaired, case .exhausted = report.outcome,
           report.coverage.searchIdentity == .fullSnapshot,
           report.coverage.propertyResults[.truthfulBadge]?.observed == .satisfied {
            var editor = start
            for step in [DraftSave.Action.edit, .save, .edit, .acknowledged(request: 1)] {
                try editor.send(step)
            }
            if !editor.state.looksSaved { return "\(scope)\nThe old acknowledgment leaves the newer edit unsaved." }
        }
        return "\(scope)\nThe expected outcome was unavailable."
    }
}
