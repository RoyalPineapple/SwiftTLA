import Testing

struct PlainDraftReducerTests {
    @Test("An ordinary reducer keeps a newer edit dirty after the old write completes")
    func keepsNewerEditsDirty() {
        var reducer = PlainDraftReducer()
        let edit = reducer.handle(.edit)
        let save = reducer.handle(.save)
        let newer = reducer.handle(.edit)
        let oldReply = reducer.handle(.complete(1))
        #expect(edit == .accepted())
        #expect(save == .accepted(.init(request: 1, revision: 1)))
        #expect(newer == .accepted())
        #expect(oldReply == .accepted())
        #expect(reducer.savedRevision == 1)
        #expect(reducer.revision == 2)
        #expect(!reducer.looksSaved)
    }
}
