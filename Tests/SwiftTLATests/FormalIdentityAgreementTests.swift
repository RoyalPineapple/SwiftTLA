@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
@testable import UpstreamParity

/// Typed formal identity gives the same answers as comparing formal values.
///
/// Each case lists two values and whether their formal values are equal, written by hand.
/// The check confirms the hand-written answer against `tlaValue`, then requires the typed
/// comparison to give it in both directions, equal values to hash alike, and the typed hash
/// input to be the canonical input of the formal value.
@Suite("Typed formal identity agrees with formal-value equality")
struct FormalIdentityAgreementTests {
    private typealias Signed = SignedBlockAlternativesModel
    private typealias Sentinel = RecordUnionSentinelModel
    private typealias Ordering = RecordUnionOrderingModel

    private struct Case<Value: TLAValueType> {
        let lhs: Value
        let rhs: Value
        let equal: Bool
        init(_ lhs: Value, _ rhs: Value, _ equal: Bool) {
            self.lhs = lhs
            self.rhs = rhs
            self.equal = equal
        }
    }

    private static func formalHash<Value: TLAValueType>(_ value: Value) -> Int {
        var hasher = Hasher()
        _combineFormalHash(value, into: &hasher)
        return hasher.finalize()
    }

    private static func canonicalHash(_ value: TLAValue) -> Int {
        var hasher = Hasher()
        _FormalHash.combine(value, into: &hasher)
        return hasher.finalize()
    }

    private static func elementHash<Value: FormalCollectionElement>(_ value: Value) -> Int {
        var hasher = Hasher()
        Value.hash(value, into: &hasher)
        return hasher.finalize()
    }

    private func checkFormal<Value: TLAValueType>(_ cases: [Case<Value>], sourceLocation: SourceLocation = #_sourceLocation) {
        for item in cases {
            let described = "\(item.lhs.tlaValue) vs \(item.rhs.tlaValue)"
            #expect((item.lhs.tlaValue == item.rhs.tlaValue) == item.equal, "expectation: \(described)", sourceLocation: sourceLocation)
            #expect(_formalValuesEqual(item.lhs, item.rhs) == item.equal, "typed: \(described)", sourceLocation: sourceLocation)
            #expect(_formalValuesEqual(item.rhs, item.lhs) == item.equal, "typed reversed: \(described)", sourceLocation: sourceLocation)
            if item.equal {
                #expect(Self.formalHash(item.lhs) == Self.formalHash(item.rhs), "hash: \(described)", sourceLocation: sourceLocation)
            }
            for value in [item.lhs, item.rhs] {
                #expect(Self.formalHash(value) == Self.canonicalHash(value.tlaValue), "canonical: \(value.tlaValue)",
                        sourceLocation: sourceLocation)
            }
        }
    }

    /// The same cases through the declared collection identity that sets and dictionaries use.
    private func checkElements<Value: FormalCollectionElement>(_ cases: [Case<Value>],
                                                              sourceLocation: SourceLocation = #_sourceLocation) {
        checkFormal(cases, sourceLocation: sourceLocation)
        for item in cases {
            let described = "\(item.lhs.tlaValue) vs \(item.rhs.tlaValue)"
            #expect(Value.equal(item.lhs, item.rhs) == item.equal, "identity: \(described)", sourceLocation: sourceLocation)
            if item.equal {
                #expect(Self.elementHash(item.lhs) == Self.elementHash(item.rhs), "identity hash: \(described)",
                        sourceLocation: sourceLocation)
            }
        }
    }

    private static let genesis = Signed.Genesis(type: "genesis", account: "pub1", balance: 3)
    private static let send = Signed.Send(previous: "h1", balance: 1, destination: "pub2", type: "send")
    private static let signature = Signed.Signature(data: "h1", signedWith: "prv1")

    @Test("integers, Booleans and formal strings, including canonically equivalent strings with distinct bytes")
    func scalars() {
        checkElements([Case(1, 1, true), Case(1, 2, false), Case(-1, 1, false)])
        checkElements([Case(true, true, true), Case(true, false, false)])
        checkElements([
            Case<FormalString>("a", "a", true), Case<FormalString>("a", "b", false), Case<FormalString>("", "", true),
            Case(FormalString(formalString: "e\u{301}"), FormalString(formalString: "\u{e9}"), false),
        ])
    }

    @Test("Functions keep scalar kinds distinct and tuple coordinates ordered")
    func mixedFormalCoordinates() {
        let boolean = TLAValue.bool(true)
        let integer = TLAValue.int(1)
        let string = TLAValue.string("one")
        let name = TLAValue.constant("one")
        let first = TLAValue.tuple([boolean, integer])
        let reversed = TLAValue.tuple([integer, boolean])
        let domain: Set<TLAValue> = [boolean, integer, string, name, first, reversed]
        #expect(domain.count == 6)
        let mappings = Dictionary(uniqueKeysWithValues: domain.sorted().enumerated().map { ($0.element, TLAValue.int($0.offset)) })
        let reordered = Dictionary(uniqueKeysWithValues: mappings.sorted { $0.key > $1.key }.map { ($0.key, $0.value) })
        #expect(TLAValue.function(mappings) == .function(reordered))
        #expect(Set(mappings.keys) == domain)
        #expect(mappings[first] != mappings[reversed])
        #expect(TLAValue.tuple([]) != .function([:]))
    }

    @Test("records compare every field, including nested records and unions")
    func records() {
        let other = Signed.Signature(data: "h1", signedWith: "prv2")
        checkElements([
            Case(Self.signature, Signed.Signature(data: "h1", signedWith: "prv1"), true),
            Case(Self.signature, other, false),
        ])
        checkElements([Case(Self.genesis, Signed.Genesis(type: "genesis", account: "pub1", balance: 2), false)])
        let signed = Signed.SignedBlock(block: .first(Self.genesis), signature: Self.signature)
        checkElements([
            Case(signed, Signed.SignedBlock(block: .first(Signed.Genesis(type: "genesis", account: "pub1", balance: 3)),
                                            signature: Signed.Signature(data: "h1", signedWith: "prv1")), true),
            Case(signed, Signed.SignedBlock(block: .second(.first(Self.send)), signature: Self.signature), false),
            Case(signed, Signed.SignedBlock(block: .first(Self.genesis), signature: other), false),
        ])
        let block = Sentinel.Block(account: "account", balance: 3)
        checkElements([
            Case(block, Sentinel.Block(account: "account", balance: 3), true),
            Case(block, Sentinel.Block(account: "NoBlock", balance: 3), false),
        ])
    }

    @Test("a record compares a field through the field type's declared identity")
    func recordFieldsUseTheirDeclaredIdentity() {
        let lhs = CoarseHolder(coarse: Coarse(value: 11), count: 1)
        let rhs = CoarseHolder(coarse: Coarse(value: 12), count: 1)
        #expect(lhs.tlaValue == rhs.tlaValue)
        #expect(!Coarse._formallyEqual(lhs.coarse, rhs.coarse))
        #expect(!CoarseHolder._formallyEqual(lhs, rhs))
        #expect(!CoarseHolder.equal(lhs, rhs))
        #expect(CoarseHolder.equal(lhs, CoarseHolder(coarse: Coarse(value: 11), count: 1)))
    }

    @Test("unions compare alternatives, and the same formal value in two alternatives is one value")
    func unions() {
        let signed = Sentinel.SignedBlock(block: Sentinel.Block(account: "NoBlock", balance: 0), signature: "NoBlock")
        checkElements([
            Case<Sentinel.Value>(.first(signed), .first(signed), true),
            Case<Sentinel.Value>(.first(signed), .second(.noBlock), false),
            Case<Sentinel.Value>(.second(.noBlock), .second(.noBlock), true),
        ])
        checkElements([
            Case<OneOf<Int, Int>>(.first(1), .second(1), true),
            Case<OneOf<Int, Int>>(.second(1), .first(1), true),
            Case<OneOf<Int, Int>>(.first(1), .second(2), false),
            Case<OneOf<Int, Int>>(.first(1), .first(2), false),
        ])
        checkElements([
            Case<OneOf<FormalSet<Int>, FormalDictionary<Int, Int>>>(.first([]), .second([:]), false),
            Case<OneOf<FormalSet<Int>, FormalDictionary<Int, Int>>>(.first([]), .first([]), true),
            Case<OneOf<FormalSet<Int>, FormalDictionary<Int, Int>>>(.second([:]), .second([:]), true),
        ])
        let first = Ordering.First(a: 1, z: 2)
        let second = Ordering.Second(a: 1, b: 2)
        checkElements([
            Case<Ordering.Value>(.first(first), .second(.first(second)), false),
            Case<Ordering.Value>(.second(.first(second)), .second(.first(Ordering.Second(a: 1, b: 2))), true),
            Case<Ordering.Value>(.second(.second(Ordering.Third(a: [], c: true))),
                                 .second(.second(Ordering.Third(a: [], c: false))), false),
        ])
        let block = Signed.Block.second(.second(.second(.first(Signed.Receive(previous: "h1", source: "h2", type: "receive")))))
        checkElements([
            Case(block, .second(.second(.second(.first(Signed.Receive(previous: "h1", source: "h2", type: "receive"))))), true),
            Case(block, .second(.second(.second(.second(Signed.ChangeRep(previous: "h1", rep: "h2", type: "receive"))))), false),
            Case(block, .first(Self.genesis), false),
        ])
    }

    @Test("sets compare members regardless of order, including members equal across union alternatives")
    func sets() {
        checkElements([
            Case(FormalSet<Int>(), FormalSet<Int>(), true),
            Case<FormalSet<Int>>([1, 2, 3], [3, 1, 2], true),
            Case<FormalSet<Int>>([1, 2], [1, 3], false),
            Case<FormalSet<Int>>([1], [1, 2], false),
        ])
        // Above the hashed threshold: members are found through their kept hashes.
        let many = 3 * FormalSet<Int>.hashedThreshold
        checkElements([
            Case(FormalSet<Int>(0..<many), FormalSet<Int>((0..<many).reversed()), true),
            Case(FormalSet<Int>(0..<many), FormalSet<Int>(Array(0..<(many - 1)) + [many]), false),
        ])
        checkElements([
            Case<FormalSet<OneOf<Int, Int>>>([.first(1)], [.second(1)], true),
            Case<FormalSet<OneOf<Int, Int>>>([.first(1), .second(2)], [.first(2), .second(1)], true),
            Case<FormalSet<OneOf<Int, Int>>>([.first(1)], [.second(2)], false),
        ])
        let lhs = Signed.SignedBlock(block: .first(Self.genesis), signature: Self.signature)
        let rhs = Signed.SignedBlock(block: .second(.first(Self.send)), signature: Self.signature)
        checkElements([
            Case<FormalSet<Signed.SignedBlock>>([lhs, rhs], [rhs, lhs], true),
            Case<FormalSet<Signed.SignedBlock>>([lhs], [rhs], false),
        ])
        checkElements([
            Case<FormalSet<FormalSet<Int>>>([[], [1]], [[1], []], true),
            Case<FormalSet<FormalSet<Int>>>([[]], [[1]], false),
        ])
    }

    @Test("dictionaries compare entries regardless of insertion order")
    func dictionaries() {
        typealias Ledger = FormalDictionary<Int, Signed.Value>
        let signed: Signed.Value = .first(Signed.SignedBlock(block: .first(Self.genesis), signature: Self.signature))
        var forward = Ledger()
        var backward = Ledger()
        for key in 1...4 { forward[key] = key.isMultiple(of: 2) ? signed : .second(.value) }
        for key in (1...4).reversed() { backward[key] = key.isMultiple(of: 2) ? signed : .second(.value) }
        var changed = forward
        changed[2] = .second(.value)
        var extended = forward
        extended[5] = signed
        checkElements([
            Case(Ledger(), Ledger(), true),
            Case(forward, backward, true),
            Case(forward, changed, false),
            Case(forward, extended, false),
            Case(Ledger(), [1: .second(.value)], false),
        ])
        checkElements([
            Case<FormalDictionary<FormalSet<Int>, OneOf<Int, Int>>>([[1, 2]: .first(1), []: .second(2)],
                                                                    [[]: .first(2), [2, 1]: .second(1)], true),
            Case<FormalDictionary<FormalSet<Int>, OneOf<Int, Int>>>([[1]: .first(1)], [[1]: .first(2)], false),
        ])
    }

    @Test("tuples and sequences compare positions in order, and Swift equality of formal tuples agrees")
    func tuplesAndSequences() {
        checkElements([
            Case(Pair<Int, FormalString>(first: 1, second: "a"), Pair(first: 1, second: "a"), true),
            Case(Pair<Int, FormalString>(first: 1, second: "a"), Pair(first: 1, second: "b"), false),
        ])
        typealias Three = Triple<Int, OneOf<Int, Int>, FormalString>
        let triples = [
            Case(Three(first: 1, second: .first(2), third: "a"), Three(first: 1, second: .second(2), third: "a"), true),
            Case(Three(first: 1, second: .first(2), third: "a"), Three(first: 1, second: .first(2), third: "b"), false),
        ]
        checkFormal(triples)
        typealias Five = Quintuple<Int, Bool, FormalString, FormalSet<Int>, OneOf<Int, Int>>
        let quintuples = [
            Case(Five(first: 1, second: true, third: "a", fourth: [1, 2], fifth: .first(3)),
                 Five(first: 1, second: true, third: "a", fourth: [2, 1], fifth: .second(3)), true),
            Case(Five(first: 1, second: true, third: "a", fourth: [1, 2], fifth: .first(3)),
                 Five(first: 1, second: false, third: "a", fourth: [1, 2], fifth: .first(3)), false),
        ]
        checkFormal(quintuples)
        // Swift equality of the formal tuple types is formal equality for values without a source issue.
        for item in triples { #expect((item.lhs == item.rhs) == item.equal) }
        for item in quintuples { #expect((item.lhs == item.rhs) == item.equal) }
        #expect(Pair<Int, OneOf<Int, Int>>(first: 1, second: .first(2)) == Pair(first: 1, second: .second(2)))
        checkElements([Case<[Int]>([], [], true), Case<[Int]>([1, 2], [1, 2], true), Case<[Int]>([1, 2], [2, 1], false)])
        checkFormal([
            Case<[OneOf<Int, Int>]>([.first(1)], [.second(1)], true),
            Case<[OneOf<Int, Int>]>([.first(1)], [.second(1), .first(1)], false),
        ])
    }

    @Test("model values hash their precomputed formal input, alike across types with the same constant")
    func modelValues() {
        checkElements([
            Case(ModelValue.first, .first, true), Case(ModelValue.first, .second, false),
            Case(ModelValue.second, .shared, false),
        ])
        checkElements([Case(OtherModelValue.shared, .shared, true), Case(OtherModelValue.shared, .other, false)])
        #expect(Self.formalHash(ModelValue.shared) == Self.formalHash(OtherModelValue.shared))
        #expect(Self.formalHash(ModelValue.shared) == Self.canonicalHash(.constant("s")))
        #expect(Self.formalHash(ModelValue.shared) != Self.canonicalHash(.string("s")))
        checkElements([
            Case<FormalSet<ModelValue>>([.first, .shared], [.shared, .first], true),
            Case<FormalSet<ModelValue>>([.first], [.shared], false),
        ])
        checkElements([
            Case<FormalDictionary<ModelValue, OneOf<ModelValue, Int>>>([.first: .first(.shared), .shared: .second(1)],
                                                                      [.shared: .second(1), .first: .first(.shared)], true),
            Case<FormalDictionary<ModelValue, OneOf<ModelValue, Int>>>([.first: .first(.shared)], [.first: .first(.second)], false),
        ])
    }

    @Test("a finite enum without a declared identity compares cases by formal value, including two cases with one value")
    func finiteEnumFormalEquality() {
        checkFormal([
            Case(Mode.on, .alsoOn, true), Case(Mode.alsoOn, .on, true), Case(Mode.on, .off, false),
            Case(Mode.off, .off, true), Case(Mode.count, .count, true), Case(Mode.count, .on, false),
        ])
        #expect(Self.formalHash(Mode.count) == Self.formalHash(2))
    }

    @Test("records of different Swift types with equal formal values hash alike, whatever their declaration order")
    func recordsAcrossTypes() {
        let declared = Self.signature
        let reordered = SignatureInOtherOrder(signedWith: "prv1", data: "h1")
        #expect(declared.tlaValue == reordered.tlaValue)
        #expect(Self.formalHash(declared) == Self.formalHash(reordered))
        checkElements([Case(reordered, SignatureInOtherOrder(signedWith: "prv1", data: "h1"), true),
                       Case(reordered, SignatureInOtherOrder(signedWith: "prv2", data: "h1"), false)])
    }

    @Test("a type's kind lists the formal cases and record names its values can have")
    func kinds() {
        #expect(Int._formalKind == .integer && Bool._formalKind == .boolean && FormalString._formalKind == .string)
        #expect(FormalSet<Int>._formalKind == .set && FormalDictionary<Int, Int>._formalKind == .function)
        // A model value that encodes its raw value as a constant; an enum whose encoding the macro cannot read.
        #expect(ModelValue._formalKind == .constant)
        #expect(Mode._formalKind == .any)
        // A hand-written type states nothing and may have any value.
        #expect(Coarse._formalKind == .any)
        #expect(SignatureInOtherOrder._formalKind == .record(namesWord: 0x7e28_7ef8_d950_0349))
        #expect(Signed.Signature._formalKind == SignatureInOtherOrder._formalKind)
        #expect(OneOf<Int, FormalString>._formalKind == _FormalKind.integer.union(.string))
    }

    @Test("kinds are disjoint exactly when no formal value can be in both")
    func disjointKinds() {
        func mayShare<First: TLAValueType, Second: TLAValueType>(_: First.Type, _: Second.Type) -> Bool {
            First._formalKind.mayShareValue(with: Second._formalKind)
        }
        #expect(!mayShare(Int.self, FormalString.self))
        #expect(!mayShare(ModelValue.self, FormalString.self))
        #expect(!mayShare(Signed.Genesis.self, Signed.Send.self))
        #expect(!mayShare(Signed.Genesis.self, Signed.NonGenesis.self))
        #expect(!mayShare(Signed.Block.self, Signed.NoBlock.self))
        #expect(!mayShare(FormalSet<Int>.self, FormalDictionary<Int, Int>.self))
        #expect(mayShare(Int.self, Int.self))
        #expect(mayShare(Signed.Signature.self, SignatureInOtherOrder.self))
        #expect(mayShare(Coarse.self, Int.self))
        #expect(mayShare(Mode.self, Int.self) && mayShare(Mode.self, FormalString.self))
        #expect(mayShare(OneOf<Int, FormalString>.self, FormalString.self))
    }

    @Test("union alternatives that may share a value still compare formal values across alternatives")
    func overlappingAlternatives() {
        let reordered = SignatureInOtherOrder(signedWith: "prv1", data: "h1")
        checkElements([
            Case<OneOf<Signed.Signature, SignatureInOtherOrder>>(.first(Self.signature), .second(reordered), true),
            Case<OneOf<Signed.Signature, SignatureInOtherOrder>>(.second(reordered), .first(Self.signature), true),
            Case<OneOf<Signed.Signature, SignatureInOtherOrder>>(
                .first(Self.signature), .second(SignatureInOtherOrder(signedWith: "prv2", data: "h1")), false),
        ])
        checkElements([
            Case<OneOf<Coarse, Int>>(.first(Coarse(value: 10)), .second(1), true),
            Case<OneOf<Coarse, Int>>(.first(Coarse(value: 10)), .second(2), false),
        ])
        checkElements([
            Case<OneOf<ModelValue, FormalString>>(.first(.shared), .second("s"), false),
            Case<OneOf<ModelValue, FormalString>>(.second("s"), .second("s"), true),
        ])
    }

    /// The words are a fixed function of the bytes, so a word the compiler emits matches the one
    /// computed at run time. The expected values were computed independently (FNV-1a 64 then the
    /// MurmurHash3 finalizer, in Python).
    @Test("string and record-name words are fixed functions of UTF-8 bytes")
    func seedlessWords() {
        #expect(_FormalHash.stringWord("") == 0xefd0_1f60_ba99_2926)
        #expect(_FormalHash.stringWord("a") == 0x82a2_a958_a9be_ce5b)
        #expect(_FormalHash.stringWord("NoHashVal") == 0x1f23_fe03_6a6b_5d0e)
        #expect(_FormalHash.stringWord("\u{e9}") == 0x9d55_ccb9_ba86_763b)
        #expect(_FormalHash.stringWord("e\u{301}") == 0x5b2b_2844_a45b_76da)
        #expect(_FormalHash.recordNamesWord([String]()) == 0x7bd3_144f_29c0_cc9e)
        #expect(_FormalHash.recordNamesWord(["data", "signedWith"]) == 0x7e28_7ef8_d950_0349)
    }
}
