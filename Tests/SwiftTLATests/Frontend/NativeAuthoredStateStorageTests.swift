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
        // Hand-written: the invariant applies the stored dictionary itself, read once for each key.
        #expect(invariant.contains("SwiftTLA._nativeFunctionValue(at: Key.`first`, in: state.state.values)"), "\(invariant)")
        #expect(invariant.contains("SwiftTLA._nativeFunctionValue(at: Key.`second`, in: state.state.values)"), "\(invariant)")
        let membership = try #require(members["_invariant1"])
        #expect(membership.contains("SwiftTLA._nativeSetContains("))
        #expect(membership.contains("SwiftTLA._nativeFunctionValue(at: Key.`second`, in: state.state.members)"))
        let shift = try #require(members["_visitSuccessors0"])
        #expect(shift.contains("var _value_values_0 = state.state.values"), "\(shift)")
        #expect(shift.contains("var _value_members_1 = state.state.members"), "\(shift)")
        #expect(shift.contains("Snapshot(state: State(values: _value_values_0, members: _value_members_1))"), "\(shift)")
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
