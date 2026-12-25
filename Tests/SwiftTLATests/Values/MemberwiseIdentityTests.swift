import SwiftTLA
import Testing

/// The record and payload-enum macros write equality and hashing from the fields, so a conformance added in an
/// extension cannot bring its own. The gate refuses such an extension too; this is the second line.
@Suite("Generated identity reads the fields")
struct MemberwiseIdentityTests {
    @Test func aRecordComparesItsFields() {
        #expect(RawPoint(x: 1) != RawPoint(x: 2))
        #expect(RawPoint(x: 1) == RawPoint(x: 1))
        #expect(Set([RawPoint(x: 1), RawPoint(x: 2), RawPoint(x: 1)]).count == 2)
    }

    @Test func aPayloadEnumComparesItsCasesAndPayloads() {
        #expect(RawSpot.at(n: 0) != RawSpot.at(n: 1))
        #expect(RawSpot.at(n: 0) != RawSpot.nowhere)
        #expect(RawSpot.at(n: 1) == RawSpot.at(n: 1))
        #expect(Set([RawSpot.at(n: 0), .at(n: 1), .nowhere, .at(n: 0)]).count == 3)
    }
}

