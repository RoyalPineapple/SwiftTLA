import Testing
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct FormalValueProjectionTests {
    @Test("a dictionary with a gap in its Int keys is an ordinary function value")
    func sparseIntKeysProject() {
        let sparse = TLAValue.function([.int(0): .int(7), .int(2): .int(9)])
        #expect([Int: Int](formalValue: sparse) == [0: 7, 2: 9])
    }

    @Test("typed projections reject element decoders that change formal values")
    func rejectsLossyElements() {
        #expect([CollidingSetMember](formalValue: .tuple([.int(1)])) == nil)
        #expect(Set<CollidingSetMember>(formalValue: .set([.int(1)])) == nil)
        #expect([Int: CollidingSetMember](formalValue: .function([.int(0): .int(1)])) == nil)
        #expect([CollidingSetMember: Int](formalValue: .function([.int(1): .int(0)])) == nil)
        #expect(LossyMemberProjectionRecord(formalValue: .record(TLARecord([.init("member", .int(1))]))) == nil)
    }

    // A stored type compares by its formal identity (R3), so no two distinct formal keys share a Swift identity.
    @Test("native storage conversion keeps every formal key")
    func nativeDictionaryConversionKeepsFormalKeys() throws {
        typealias Key = GeneratedSwiftRecord.Packet
        typealias Authored = [Key: Int]
        let first = Key(count: 0, ready: false)
        let different = Key(count: 1, ready: true)

        let valid: FormalDictionary<Key, Int> = [first: 7, different: 9]
        let projected: Authored = try _NativeMachineOperations.checkedProjection(valid)
        #expect(projected == [first: 7, different: 9])
        #expect(projected.tlaValue == valid.tlaValue)
    }

    @Test("generated set projection rejects colliding formal members")
    func rejectsGeneratedSetProjectionCollisions() throws {
        let source: Set<CollidingSetMember> = [.init(id: 1), .init(id: 2)]
        #expect(throws: TLAStateProjectionDiagnostic.invalidValue(path: "duplicate formal set element")) {
            try TLAStateProjection.losslessSet(source, project: \.tlaValue)
        }
        #expect(try TLAStateProjection.losslessSet(Set([1, 2]), project: \.tlaValue) == .set([.int(1), .int(2)]))
    }

    @Test("nominal projections retain byte-exact strings and distinguish model values")
    func rejectsChangedScalarIdentity() {
        #expect(ByteExactProjectionCase(formalValue: .string("\u{e9}")) == .composed)
        #expect(ByteExactProjectionCase(formalValue: .string("e\u{301}")) == nil)
        #expect(ByteExactProjectionCase(formalValue: .constant("\u{e9}")) == nil)
    }
}
