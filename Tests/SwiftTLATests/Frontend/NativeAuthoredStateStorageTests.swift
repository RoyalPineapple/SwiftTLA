import Testing
import SwiftTLA

/// Authored `FormalDictionary` storage over the author's own formal types is the native dictionary type.
/// Generated code reads and writes it directly, with no projection in either direction.
@Suite("Native authored state storage")
struct NativeAuthoredStateStorageTests {
    private func generatedMembers() throws -> [String: String] {
        try generatedMemberSources(of: "SharedIdentityStateModel", in: "NativeAuthoredStateStorageFixtures.swift")
    }

    @Test("Reads and successor writes use the stored dictionary directly")
    func storageIsReadAndWrittenDirectly() throws {
        let members = try generatedMembers()
        let invariant = try #require(members["_invariant0"])
        // Hand-written: each invariant reads the author's own property on the model its caller built from the stored state.
        #expect(invariant.contains("model _model: "), "\(invariant)")
        #expect(!invariant.contains("_authoredModel("), "\(invariant)")
        #expect(invariant.contains("return _model.`bounded`"), "\(invariant)")
        let membership = try #require(members["_invariant1"])
        #expect(!membership.contains("_authoredModel("), "\(membership)")
        #expect(membership.contains("return _model.`membersKnown`"), "\(membership)")
        // The state is loaded into the author's struct once, and every invariant reads that one load.
        let violated = try #require(members["violatedInvariants"])
        #expect(violated.components(separatedBy: "Self._authoredModel(_execution)").count == 2, "\(violated)")
        #expect(violated.contains("_invariant0(in: _execution, model: _loaded.get()"), "\(violated)")
        #expect(violated.contains("_invariant1(in: _execution, model: _loaded.get()"), "\(violated)")
        // The successor stores the author's updated dictionaries as they are, from the struct its caller loaded.
        let shift = try #require(members["_visitSuccessors0"])
        #expect(shift.contains("let _model = try _loaded.get()"), "\(shift)")
        #expect(!shift.contains("_authoredModel("), "\(shift)")
        #expect(shift.contains("SwiftTLA._authoredStep($0.`shift`())"), "\(shift)")
        #expect(shift.contains("Snapshot(state: State(values: _next.values, members: _next.members))"), "\(shift)")
        for (name, source) in members {
            #expect(!source.contains("checkedProjection") && !source.contains("_nativeCheckedProjection"), "\(name) projects stored state")
        }
    }

    private typealias Model = SharedIdentityStateModel

    @Test("Successors and invariant verdicts follow the specification")
    func behaviourFollowsTheSpecification() throws {
        let initial = try Model.Machine.makeMachine()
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
