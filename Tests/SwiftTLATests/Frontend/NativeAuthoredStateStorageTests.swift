import Testing
import SwiftTLA

/// Authored `FormalDictionary` storage over the author's own formal types is the native dictionary type.
/// Generated code reads and writes it directly, with no projection in either direction.
@Suite("Native authored state storage")
struct NativeAuthoredStateStorageTests {
    @Test("The original and the shifted dictionary remain independent")
    func storageIsReadAndWrittenDirectly() throws {
        var subject = try Model.Subject.makeMachine()
        let original = subject.snapshot
        try subject.step(.shift)
        #expect(original.state.values[.first] == 0)
        #expect(original.state.members[.first] == [])
        #expect(subject.state.values[.first] == 2)
        #expect(subject.state.members[.first] == [.first])
        #expect(Set([original, subject.snapshot]).count == 2)
        #expect(try original.satisfies(.bounded))
        #expect(try original.satisfies(.membersKnown))
        #expect(try subject.satisfies(.bounded))
        #expect(try subject.satisfies(.membersKnown))
    }

    private typealias Model = SharedIdentityStateModel

    @Test("Successors and invariant verdicts follow the specification")
    func behaviourFollowsTheSpecification() throws {
        let initial = try Model.Subject.makeMachine()
        #expect(initial.state.values == [.first: 0, .second: 1])
        #expect(try initial.violatedInvariants(atLevel: 0).isEmpty)
        let successors = try initial.successors(for: .shift)
        #expect(successors.map(\.state.values) == [[.first: 2, .second: 1]])
        #expect(successors.map(\.state.members) == [[.first: [.first], .second: [.first]]])
        let shifted = try #require(successors.first)
        #expect(try shifted.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try shifted.successors(for: .shift).isEmpty)
    }
}
