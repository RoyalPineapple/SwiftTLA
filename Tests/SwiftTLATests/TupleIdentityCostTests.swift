import Testing
import SwiftTLA

/// A seen-state key that is a library tuple of formal collections (nano-medium's VIEW) is hashed and compared
/// once per probe. Neither may convert a member to its formal value: that walks every collection in full.
@Suite("Tuple identity cost")
struct TupleIdentityCostTests {
    @Test("Hashing and comparing a Pair of formal dictionaries converts no member to its formal value")
    func pairIdentityConvertsNoMember() {
        let counter = ConversionCounter()
        var ledger = FormalDictionary<CountedInteger, CountedInteger>()
        for index in 0..<100 {
            ledger[CountedInteger(index, counter: counter)] = CountedInteger(index * 2, counter: counter)
        }
        let key = Pair(first: ledger, second: ledger)
        let same = Pair(first: ledger, second: ledger)
        for _ in 0..<10 {
            _ = key.hashValue
            #expect(key == same)
        }
        #expect(counter.count == 0, "construction, hashing and comparing converted \(counter.count) members")
    }

    @Test("The generated checker and capture use formal keys for both tuple views")
    func tupleViewsUseFormalProbeKeys() throws {
        let members = try generatedMemberSources(of: "TupleViewIdentityModel", in: "TupleIdentityCostFixtures.swift")
        let scenario = try #require(members["ValidationScenario"])
        #expect(scenario.matches(of: #/SwiftTLA\._NativeViewKey\(/#).count == 4)
        #expect(scenario.contains("value: identity.value"))
    }

    @Test("Constructing and probing a tuple view key checks no source issues and converts no values")
    func tupleViewKeyUsesFormalOperations() {
        let conversions = ConversionCounter()
        let sourceReads = ConversionCounter()
        func number(_ value: Int) -> CountedInteger {
            CountedInteger(value, counter: conversions, sourceReads: sourceReads)
        }

        var ledger = FormalDictionary<CountedInteger, CountedInteger>()
        var sameLedger = FormalDictionary<CountedInteger, CountedInteger>()
        for index in 0..<100 { ledger[number(index)] = number(index * 2) }
        for index in (0..<100).reversed() { sameLedger[number(index)] = number(index * 2) }
        var differentLedger = sameLedger
        differentLedger[number(99)] = number(-1)

        let key = _NativeViewKey(Pair(first: ledger, second: ledger))
        let same = _NativeViewKey(Pair(first: sameLedger, second: sameLedger))
        let different = _NativeViewKey(Pair(first: sameLedger, second: differentLedger))
        let seen = [key: 1]
        for _ in 0..<10 {
            #expect(seen[same] == 1)
            #expect(seen[different] == nil)
            #expect(key != different)
        }
        #expect(conversions.count == 0)
        #expect(sourceReads.count == 0)

        // The same inputs through public equality exercise the counting witness.
        #expect(key.value == same.value)
        #expect(sourceReads.count > 0)
    }
}
