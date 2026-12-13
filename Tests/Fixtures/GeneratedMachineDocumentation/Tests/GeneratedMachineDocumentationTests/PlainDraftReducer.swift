/// The existing side of the shadow pilot. It uses only ordinary Swift values.
struct PlainDraftReducer {
    enum Event {
        case edit
        case save
        case complete(Int)
    }

    struct Write: Equatable {
        let request: Int
        let revision: Int
    }

    enum Decision: Equatable {
        case ignored
        case accepted(Write? = nil)
    }

    private(set) var revision = 0
    private(set) var savedRevision = 0
    private var nextRequest = 1
    private var pending: [Int: Int] = [:]

    var looksSaved: Bool { savedRevision == revision }

    mutating func handle(_ event: Event) -> Decision {
        switch event {
        case .edit:
            guard revision < 2 else { return .ignored }
            revision += 1
            return .accepted()
        case .save:
            guard !looksSaved, pending.count < 2, nextRequest <= 4 else { return .ignored }
            let write = Write(request: nextRequest, revision: revision)
            pending[write.request] = write.revision
            nextRequest += 1
            return .accepted(write)
        case .complete(let request):
            guard let written = pending.removeValue(forKey: request) else { return .ignored }
            savedRevision = max(savedRevision, written)
            return .accepted()
        }
    }
}

/// The ordinary feature boundary. Only decisions from the reducer reach its transport.
struct PlainDraftFeature {
    private(set) var reducer = PlainDraftReducer()
    private let issue: (PlainDraftReducer.Write) -> Void

    init(issue: @escaping (PlainDraftReducer.Write) -> Void) {
        self.issue = issue
    }

    mutating func send(_ event: PlainDraftReducer.Event) -> PlainDraftReducer.Decision {
        let decision = reducer.handle(event)
        if case .accepted(let write?) = decision { issue(write) }
        return decision
    }
}
