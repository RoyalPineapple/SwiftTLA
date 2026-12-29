@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

// Simulate the old name-only record and a record for an earlier declaration in this source file.
extension SwiftTLAGateRecord {
    fileprivate var _symmetry_SwiftTLATestingTests: [String: ValueSymmetryRecord] {
        let facts = ValueSymmetryRecord(enums: [], texts: [])
        return ["StaleCounter": facts, "StaleGateRecordFixtures.swift:StaleCounter:0": facts]
    }
}

@TLAModel
struct StaleCounter {
    private(set) var value = 0
    @Action mutating func reset() { value = 0 }
}
