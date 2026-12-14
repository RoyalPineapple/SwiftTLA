import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// Native collections that differ only by identity, and values of one Swift
/// type, project without an untyped value and agree with the formal read-back.
struct DirectProjectionTests {
    typealias Packet = GeneratedSwiftRecord.Packet

    static let readyless = Packet(count: 0, ready: false)
    static let counted = Packet(count: 1, ready: false)
    static let ready = Packet(count: 1, ready: true)

    private func outcome<Value>(_ body: () throws -> Value) -> Result<Value, TLAStateProjectionDiagnostic> {
        do { return .success(try body()) } catch let error as TLAStateProjectionDiagnostic {
            return .failure(error)
        } catch {
            Issue.record("unexpected error \(error)")
            return .failure(.invalidValue(path: "unexpected"))
        }
    }

    /// The direct projection returns what the formal read-back returns, or throws what it throws.
    private func expectAgreement<Source: TLAValueType, Target: TLAValueType & Equatable>(
        _ source: Source, direct: (Source) throws -> Target, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let expected = outcome { try formalReadBack(source, as: Target.self) }
        let actual = outcome { try direct(source) }
        switch (expected, actual) {
        case (.success(let expected), .success(let actual)):
            #expect(actual == expected, sourceLocation: sourceLocation)
            #expect(actual.tlaValue == expected.tlaValue, sourceLocation: sourceLocation)
        case (.failure(let expected), .failure(let actual)):
            #expect(actual == expected, sourceLocation: sourceLocation)
        default:
            Issue.record("direct projection \(actual) disagrees with read-back \(expected)", sourceLocation: sourceLocation)
        }
    }

    @Test("dictionaries relabeled to a structural identity agree with the formal read-back")
    func dictionariesAgree() {
        typealias Target = _NativeDictionary<StructuralPacketIdentity, Int>
        let sources: [FormalDictionary<Packet, Int>] = [
            [:], [Self.readyless: 7], [Self.readyless: 7, Self.counted: 8, Self.ready: 9]
        ]
        for source in sources {
            expectAgreement(source) { try _NativeMachineOperations.checkedProjection($0) as Target }
        }
    }

    @Test("dictionary keys that share one target identity are rejected as the read-back rejects them")
    func dictionaryKeyCollisionsAgree() throws {
        typealias Target = _NativeDictionary<SourceEqualPacketIdentity, Int>
        let colliding: FormalDictionary<Packet, Int> = [Self.readyless: 7, Self.counted: 8]
        try #require(colliding.count == 2 && colliding.sourceIssue == nil)
        #expect(throws: TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: Target.self))) {
            try _NativeMachineOperations.checkedProjection(colliding) as Target
        }
        let sources: [FormalDictionary<Packet, Int>] = [colliding, [Self.readyless: 7, Self.ready: 9], [:]]
        for source in sources {
            expectAgreement(source) { try _NativeMachineOperations.checkedProjection($0) as Target }
        }
    }

    @Test("dictionaries of sets and of unions relabel their values and agree with the formal read-back")
    func nestedValuesAgree() {
        typealias Sets = _NativeDictionary<Int, StructuralPacketSetIdentity>
        let sets: [FormalDictionary<Int, FormalSet<Packet>>] = [
            [:], [1: []], [1: [Self.readyless, Self.counted], 2: [Self.ready], 3: []]
        ]
        for source in sets {
            expectAgreement(source) { try _NativeMachineOperations.checkedProjection($0) as Sets }
        }
        typealias Unions = _NativeDictionary<StructuralPacketIdentity, StructuralPacketOrIntIdentity>
        let unions: [FormalDictionary<Packet, OneOf<Packet, Int>>] = [
            [Self.readyless: .first(Self.ready), Self.counted: .second(3), Self.ready: .second(0)]
        ]
        for source in unions {
            expectAgreement(source) { try _NativeMachineOperations.checkedProjection($0) as Unions }
        }
    }

    @Test("sets relabeled to another identity agree with the formal read-back, including collisions")
    func setsAgree() throws {
        typealias Target = _NativeSet<SourceEqualPacketIdentity>
        let colliding: FormalSet<Packet> = [Self.readyless, Self.counted]
        try #require(colliding.count == 2 && colliding.sourceIssue == nil)
        #expect(throws: TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: Target.self))) {
            try _NativeMachineOperations.checkedProjection(colliding) as Target
        }
        let sources: [FormalSet<Packet>] = [colliding, [Self.readyless, Self.ready], []]
        for source in sources {
            expectAgreement(source) { try _NativeMachineOperations.checkedProjection($0) as Target }
        }
        let structural: FormalSet<Packet> = [Self.readyless, Self.counted, Self.ready]
        expectAgreement(structural) { try _NativeMachineOperations.checkedProjection($0) as _NativeSet<StructuralPacketIdentity> }
    }

    @Test("sources whose distinct members share a formal value are rejected before relabeling")
    func sourceIssuesAgree() throws {
        let keys: _NativeDictionary<CollidingMemberIdentity, Int> = [.init(id: 1): 1, .init(id: 2): 2]
        let members: _NativeSet<CollidingMemberIdentity> = [.init(id: 1), .init(id: 2)]
        try #require(keys.sourceIssue != nil && members.sourceIssue != nil)
        #expect(throws: TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: type(of: keys)))) {
            try _NativeMachineOperations.checkedProjection(keys) as _NativeDictionary<CollidingMemberRelabeledIdentity, Int>
        }
        expectAgreement(keys) {
            try _NativeMachineOperations.checkedProjection($0) as _NativeDictionary<CollidingMemberRelabeledIdentity, Int>
        }
        expectAgreement(members) {
            try _NativeMachineOperations.checkedProjection($0) as _NativeSet<CollidingMemberRelabeledIdentity>
        }
    }

    @Test("same-type state collections project to the value their formal form decodes to")
    func sameTypeCollectionsMatchTheirFormalForm() throws {
        typealias Allocation = FormalDictionary<Packet, FormalSet<Packet>>
        let sources: [Allocation] = [[:], [Self.readyless: []], [Self.readyless: [Self.counted, Self.ready], Self.ready: []]]
        for source in sources {
            let projected = try _NativeMachineOperations.checkedProjection(source) as Allocation
            #expect(projected == Allocation(formalValue: source.tlaValue))
        }
        let issue: _NativeDictionary<CollidingMemberIdentity, Int> = [.init(id: 1): 1, .init(id: 2): 2]
        #expect(throws: TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: type(of: issue)))) {
            try _NativeMachineOperations.checkedProjection(issue) as _NativeDictionary<CollidingMemberIdentity, Int>
        }
    }

    // A member reads back from its formal value as `id: 0`. Keeping `id: 7` shows
    // that the value never passed through its untyped form.
    @Test("identity relabeling and same-type projection keep the source Swift values")
    func directPathKeepsSourceValues() throws {
        let member = CollidingSetMember(id: 7)
        #expect(try formalReadBack(member, as: CollidingSetMember.self).id == 7)
        #expect(try (_NativeMachineOperations.checkedProjection(member) as CollidingSetMember).id == 7)

        let values: _NativeDictionary<Int, CollidingMemberIdentity> = [1: member]
        typealias Values = _NativeDictionary<Int, CollidingMemberRelabeledIdentity>
        #expect(try formalReadBack(values, as: Values.self)[1]?.id == 0)
        #expect(try (_NativeMachineOperations.checkedProjection(values) as Values)[1]?.id == 7)

        let sameType = try _NativeMachineOperations.checkedProjection(values) as _NativeDictionary<Int, CollidingMemberIdentity>
        #expect(sameType[1]?.id == 7)

        let members: _NativeSet<CollidingMemberIdentity> = [member]
        #expect(try (_NativeMachineOperations.checkedProjection(members) as _NativeSet<CollidingMemberIdentity>).map(\.id) == [7])
        typealias Members = _NativeSet<CollidingMemberRelabeledIdentity>
        #expect(try formalReadBack(members, as: Members.self).map(\.id) == [0])
        #expect(try (_NativeMachineOperations.checkedProjection(members) as Members).map(\.id) == [7])
    }
}
