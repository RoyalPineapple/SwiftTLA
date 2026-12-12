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
}
