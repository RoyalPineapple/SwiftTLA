import Foundation
import GeneratedMachineDocumentation
import SwiftTLA
import Testing

@MainActor
struct DraftSaveClientTests {
    @Test("Publishing a save leaves no pending output for the next command")
    func committedOutputIsNotSentAgain() throws {
        var draft = try DraftSave.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        #expect(try draft.send(.edit).isEmpty)
        #expect(try draft.send(.save) == [.write(request: 1, revision: 1)])
        let saved = draft.snapshot
        #expect(try draft.send(.edit).isEmpty)
        #expect(try draft.send(.save) == [.write(request: 2, revision: 2)])
        #expect(saved.firstRevision == 1 && saved.secondRequest == 0)
    }

    @Test("Retired request IDs cannot complete a reused slot after cancellation or timeout")
    func retiresTheOriginalRequestBeforeRetry() throws {
        let transport = DraftSaveTransport()
        let editor = try transport.open()
        try editor.handle(.edit)
        try editor.handle(.save)
        try editor.handle(.cancelled(request: 1))
        try editor.handle(.save)

        let retry = editor.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "firstRequest == request || secondRequest == request does not hold")) {
            try editor.handle(.completed(request: 1))
        }
        #expect(editor.snapshot == retry)
        try editor.handle(.timedOut(request: 2))
        try editor.handle(.save)

        let latestRetry = editor.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "firstRequest == request || secondRequest == request does not hold")) {
            try editor.handle(.completed(request: 2))
        }
        #expect(editor.snapshot == latestRetry)
        try editor.handle(.completed(request: 3))
        #expect(editor.state.looksSaved)
        #expect(transport.writes == [.write(request: 1, revision: 1), .write(request: 2, revision: 1),
                                     .write(request: 3, revision: 1)])
    }

    @Test("The app distinguishes a retired callback from a refusal with a matching pending write")
    func explainsACompletionRefusalWithoutPrintingIDs() throws {
        let editor = try DraftSaveTransport().open()
        try editor.handle(.edit)
        try editor.handle(.save)
        try editor.handle(.cancelled(request: 1))
        try editor.handle(.save)

        let stale: DraftSaveClient.Event = .completed(request: 1)
        let before = editor.snapshot
        do {
            try editor.handle(stale)
            Issue.record("Expected the old completion to be refused")
        } catch {
            #expect(editor.refusalSummary(for: stale, error: error)
                == "No pending write matched the completion. It may have finished, timed out, or been canceled.")
        }
        #expect(editor.snapshot == before)
        // Simulate a caller reporting refusal despite a matching pending request.
        #expect(editor.refusalSummary(for: .completed(request: 2), error: GeneratedMachineError.noMatchingSuccessor(reason: "firstRequest == request || secondRequest == request does not hold"))
            == "A pending write matched the completion. Check the callback wiring.")
        try editor.handle(.completed(request: 2))
        #expect(editor.state.looksSaved)
    }

    @Test("The app's default failure text omits private identifiers from an underlying error")
    func keepsUnderlyingErrorDetailsOutOfTheDefaultSummary() throws {
        struct PrivateFailure: Error, CustomStringConvertible {
            let description = "request=opaque-test-id credential=example-credential"
        }

        let editor = try DraftSaveClient(persist: { _ in throw PrivateFailure() }, issue: { _ in
            Issue.record("An uncommitted event must not issue a request")
        })
        let before = editor.snapshot
        do {
            try editor.handle(.edit)
            Issue.record("Expected the test journal to reject the commit")
        } catch {
            #expect(error is PrivateFailure)
            let text = editor.refusalSummary(for: .edit, error: error)
            #expect(text == "The editor did not apply this event.")
            #expect(!text.contains("opaque-test-id"))
            #expect(!text.contains("example-credential"))
        }
        #expect(editor.snapshot == before)
    }

    @Test("Two replies can arrive out of order without clearing a newer edit or accepting a duplicate")
    func handlesOutOfOrderAndDuplicateReplies() throws {
        let transport = DraftSaveTransport()
        let editor = try transport.open()
        try editor.handle(.edit)
        try editor.handle(.save)
        try editor.handle(.edit)
        #expect(!editor.state.looksSaved)
        try editor.handle(.save)
        #expect(transport.writes == [.write(request: 1, revision: 1), .write(request: 2, revision: 2)])

        try editor.handle(.completed(request: 2))
        try editor.handle(.completed(request: 1))
        let finished = editor.snapshot
        #expect(editor.state.savedRevision == 2)
        #expect(editor.state.looksSaved)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "firstRequest == request || secondRequest == request does not hold")) {
            try editor.handle(.completed(request: 1))
        }
        #expect(editor.snapshot == finished)
        #expect(transport.writes.count == 2)
    }

    @Test("A truthful saved badge cannot prevent a stale write at the service")
    func distinguishesBadgeFromStoredContents() throws {
        struct Content: Equatable {
            let revision: Int
            let text: String
        }

        for checksRevision in [false, true] {
            let transport = DraftSaveTransport()
            let editor = try transport.open()
            var text = "first draft"
            var pending: [Int: Content] = [:]
            transport.onWrite = { request in
                switch request {
                case .write(let id, let revision):
                    pending[id] = Content(revision: revision, text: text)
                }
            }
            defer { transport.onWrite = nil }
            try editor.handle(.edit)
            try editor.handle(.save)
            text = "newer draft"
            try editor.handle(.edit)
            try editor.handle(.save)

            let first = Content(revision: 1, text: "first draft")
            let newer = Content(revision: 2, text: "newer draft")
            #expect(pending == [1: first, 2: newer])
            var stored = Content(revision: 0, text: "")
            for id in [2, 1] {
                let write = try #require(pending[id])
                if !checksRevision || write.revision > stored.revision { stored = write }
                try editor.handle(.completed(request: id))
            }

            #expect(editor.state.looksSaved)
            #expect(editor.state.savedRevision == 2)
            #expect(stored == (checksRevision ? newer : first))
        }
    }

    @Test("A failed journal write publishes nothing and the receiver sees one committed request after retry")
    func publishesAfterPersistenceAndSupportsReceiverReentry() throws {
        let transport = DraftSaveTransport()
        let editor = try transport.open()
        try editor.handle(.edit)
        let before = editor.snapshot
        let persisted = transport.persisted
        transport.failPersistence = true
        #expect(throws: DraftSaveTransport.Failure.full) { try editor.handle(.save) }
        #expect(editor.snapshot == before)
        #expect(transport.persisted == persisted)
        #expect(transport.writes.isEmpty)

        transport.failPersistence = false
        var received: Result<Void, any Error>?
        transport.onWrite = { request in
            #expect(request == .write(request: 1, revision: 1))
            #expect(editor.state.firstRequest == 1)
            #expect(transport.persisted != persisted)
            received = Result { try editor.handle(.completed(request: 1)) }
        }
        defer { transport.onWrite = nil }
        try editor.handle(.save)
        let result = try #require(received)
        try result.get()
        #expect(editor.state.firstRequest == 0)
        #expect(editor.state.looksSaved)
        #expect(transport.writes == [.write(request: 1, revision: 1)])
    }

    @Test("The app hands off an immutable write and applies the returned event on its original actor")
    func handsOffTypedRequestsAcrossActors() async throws {
        let transport = DraftSaveTransport()
        let editor = try transport.open()
        let service = DraftSaveServiceProbe()
        try editor.handle(.edit)
        try editor.handle(.save)
        let first = try #require(transport.writes.first)
        let firstCompletion = await service.completion(for: first)

        try editor.handle(.edit)
        try editor.handle(.save)
        let newer = try #require(transport.writes.last)
        let newerCompletion = await service.completion(for: newer)
        let received = await service.received
        #expect(received == [.write(request: 1, revision: 1), .write(request: 2, revision: 2)])
        #expect(editor.state.firstRequest == 1 && editor.state.secondRequest == 2)

        try editor.handle(firstCompletion)
        #expect(editor.state.revision == 2 && editor.state.savedRevision == 1)
        #expect(!editor.state.looksSaved)
        try editor.handle(newerCompletion)
        #expect(editor.state.looksSaved)
        #expect(transport.writes == received)
    }

    @Test("Restart replays the journal silently and reconciles writes by the original IDs")
    func restoresAndReconcilesThePendingWrites() throws {
        let transport = DraftSaveTransport()
        do {
            let editor = try transport.open()
            try editor.handle(.edit)
            try editor.handle(.save)
            try editor.handle(.edit)
            try editor.handle(.save)
        }

        let persisted = try #require(transport.persisted)
        let originalWrites = transport.writes
        let restored = try transport.open(restoring: persisted)
        #expect(transport.writes == originalWrites)
        #expect(restored.state.firstRequest == 1)
        #expect(restored.state.secondRequest == 2)

        // Request 1 reached the service while this editor was closed.
        try restored.reconcile(knownCommitted: [1])
        #expect(transport.writes == originalWrites + [.write(request: 2, revision: 2)])
        #expect(restored.state.savedRevision == 1)
        #expect(!restored.state.looksSaved)
        try restored.handle(.completed(request: 2))
        #expect(restored.state.looksSaved)
    }

    @Test("Version-zero events migrate on the next commit, while corrupt data and unknown versions are refused")
    func migratesOrRefusesACandidateJournal() throws {
        struct VersionZero: Encodable {
            let version = 0
            let events: [DraftSave.Action] = [.edit]
        }
        struct Version: Decodable { let version: Int }
        let transport = DraftSaveTransport()
        let client = try transport.open(restoring: JSONEncoder().encode(VersionZero()))
        #expect(client.state.revision == 1)
        #expect(transport.writes.isEmpty)
        try client.handle(.save)
        let persisted = try #require(transport.persisted)
        #expect(try JSONDecoder().decode(Version.self, from: persisted).version == 1)

        #expect(throws: DraftSaveClient.RestoreError.unsupportedVersion(2)) {
            try transport.open(restoring: Data(#"{"version":2}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try transport.open(restoring: Data("incomplete".utf8))
        }
        #expect(transport.writes == [.write(request: 1, revision: 1)])
    }
}

private actor DraftSaveServiceProbe {
    private(set) var received: [DraftSave.Output] = []

    func completion(for request: DraftSave.Output) -> DraftSaveClient.Event {
        received.append(request)
        switch request {
        case .write(let id, _): return .completed(request: id)
        }
    }
}

@MainActor
private final class DraftSaveTransport {
    enum Failure: Error, Equatable { case full }

    var persisted: Data?
    var writes: [DraftSave.Output] = []
    var failPersistence = false
    var onWrite: ((DraftSave.Output) -> Void)?

    func open(restoring data: Data? = nil) throws -> DraftSaveClient {
        try DraftSaveClient(restoring: data, persist: { bytes in
            if self.failPersistence { throw Failure.full }
            self.persisted = bytes
        }, issue: { request in
            self.writes.append(request)
            self.onWrite?(request)
        })
    }
}
