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
    private struct CheckRequest: Equatable, Sendable {
        let id = UUID()
        let repaired: Bool
    }

    @State private var transport = DemoTransport()
    @State private var editor: DraftSaveClient?
    @State private var checkResult = ""
    @State private var error = ""
    @State private var checkRequest: CheckRequest?

    private var checking: Bool { checkRequest != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Check the save badge") {
                    Button("Find and replay the defect") { check(repaired: false) }
                        .disabled(checking)
                        .accessibilityIdentifier("draft-save.find-defect")
                    Button("Check the repair") { check(repaired: true) }
                        .disabled(checking)
                        .accessibilityIdentifier("draft-save.check-repair")
                    if checking { ProgressView() }
                    if !checkResult.isEmpty {
                        Text(checkResult)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("draft-save.check-result")
                    }
                }

                Section("Try the repaired editor") {
                    if let editor {
                        LabeledContent("Revision", value: "\(editor.state.revision)")
                        LabeledContent("Saved revision", value: "\(editor.state.savedRevision)")
                        Text(editor.state.looksSaved ? "Saved" : "Unsaved edits")
                            .accessibilityIdentifier("draft-save.badge")
                        Button("Edit") { send(.edit, to: editor) }
                            .accessibilityIdentifier("draft-save.edit")
                        Button("Save") { send(.save, to: editor) }
                            .accessibilityIdentifier("draft-save.save")
                        ForEach(transport.pending, id: \.self) { request in
                            switch request {
                            case .write(let id, let revision):
                                Button("Acknowledge revision \(revision)") {
                                    if send(.completed(request: id), to: editor) { transport.remove(request) }
                                }
                                .accessibilityIdentifier("draft-save.acknowledge.\(id)")
                            }
                        }
                    } else {
                        Button("Open draft") {
                            do { editor = try transport.open() } catch { self.error = "Could not open this draft." }
                        }
                        .accessibilityIdentifier("draft-save.open")
                    }
                    if !error.isEmpty { Text(error) }
                }
            }
            .navigationTitle("Draft Save")
            .task(id: checkRequest) { [request = checkRequest] in
                if let request { await completeCheck(request) }
            }
            .onDisappear { checkRequest = nil }
        }
    }

    @discardableResult
    private func send(_ event: DraftSaveClient.Event, to editor: DraftSaveClient) -> Bool {
        do {
            try editor.handle(event)
            error = ""
            return true
        } catch {
            self.error = editor.refusalSummary(for: event, error: error)
            return false
        }
    }

    private func check(repaired: Bool) {
        guard !checking else { return }
        checkResult = ""
        checkRequest = CheckRequest(repaired: repaired)
    }

    private func completeCheck(_ request: CheckRequest) async {
        guard checkRequest == request, !Task.isCancelled else { return }
        defer { if checkRequest == request { checkRequest = nil } }
        do {
            #if compiler(>=6.2)
            let result = try await DraftSaveWalkthrough.runAsync(repaired: request.repaired)
            #else
            let repaired = request.repaired
            async let checked = DraftSaveWalkthrough.run(repaired: repaired)
            let result = try await checked
            #endif
            try Task.checkCancellation()
            guard checkRequest == request else { return }
            checkResult = result
        } catch is CancellationError {
            return
        } catch {
            guard checkRequest == request, !Task.isCancelled else { return }
            checkResult = "Could not complete the draft check. \(error.localizedDescription)"
        }
    }
}
