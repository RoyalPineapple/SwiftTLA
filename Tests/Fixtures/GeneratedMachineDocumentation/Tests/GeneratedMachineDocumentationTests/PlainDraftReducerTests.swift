import Testing

struct PlainDraftReducerTests {
    @Test("An ordinary reducer keeps a newer edit dirty after the old write completes")
    func keepsNewerEditsDirty() {
        var delivered: [PlainDraftReducer.Write] = []
        var feature = PlainDraftFeature { delivered.append($0) }
        let edit = feature.send(.edit)
        let save = feature.send(.save)
        let newer = feature.send(.edit)
        let oldReply = feature.send(.complete(1))
        #expect(edit == .accepted())
        #expect(save == .accepted(.init(request: 1, revision: 1)))
        #expect(newer == .accepted())
        #expect(oldReply == .accepted())
        #expect(feature.reducer.savedRevision == 1)
        #expect(feature.reducer.revision == 2)
        #expect(!feature.reducer.looksSaved)
        #expect(delivered == [.init(request: 1, revision: 1)])
    }
}
