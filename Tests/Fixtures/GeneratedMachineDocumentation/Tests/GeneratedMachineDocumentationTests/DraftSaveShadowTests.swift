import GeneratedMachineDocumentation
import SwiftTLA
import Testing

@MainActor
struct DraftSaveShadowTests {
    @Test("The plain reducer owns effects while the shadow detects a wrong request even when the states agree")
    func catchesAnEffectDivergenceWithoutDuplicatingWrites() throws {
        typealias Reducer = PlainDraftReducer
        let events: [Reducer.Event] = [.edit, .save, .edit, .save, .complete(1), .complete(2), .complete(1)]
        let writes: [Reducer.Write] = [.init(request: 1, revision: 1), .init(request: 2, revision: 2)]

        for corrupt in [false, true] {
            var delivered: [Reducer.Write] = []
            var original = PlainDraftFeature { delivered.append($0) }
            var proposed: [Reducer.Write] = []
            var differingRequests: [Int] = []
            let shadow = try DraftSaveClient(persist: { _ in }, issue: { command in
                switch command {
                case .write(let request, let revision):
                    let sentRevision = corrupt && request == 2 ? revision - 1 : revision
                    proposed.append(.init(request: request, revision: sentRevision))
                }
            })

            for (index, event) in events.enumerated() {
                let decision = original.send(event)
                let expected: [Reducer.Write] = if case .accepted(let request?) = decision { [request] } else { [] }

                proposed.removeAll()
                let shadowEvent: DraftSaveClient.Event = switch event {
                case .edit: .edit
                case .save: .save
                case .complete(let request): .completed(request: request)
                }
                var accepted = true
                do {
                    try shadow.handle(shadowEvent)
                } catch GeneratedMachineError.noMatchingSuccessor {
                    accepted = false
                }
                #expect(accepted == (decision != .ignored))
                #expect(shadow.state.revision == original.reducer.revision)
                #expect(shadow.state.savedRevision == original.reducer.savedRevision)
                #expect(shadow.state.looksSaved == original.reducer.looksSaved)
                if proposed != expected { differingRequests.append(index + 1) }
            }

            try #require(differingRequests == (corrupt ? [4] : []))
            try #require(delivered == writes)
            let caseName = corrupt ? "seeded wrong revision" : "matching shadow"
            print("Draft Save pilot · \(caseName) · authoritative writes: \(delivered.count) · divergent events: \(differingRequests)")
        }
    }
}
