@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

// Simulate the old name-only record and a record for an earlier declaration in this source file.
extension SwiftTLAGateRecord {
    fileprivate var _record_SwiftTLATestingTests: [String] {
        ["StaleCounter", "StaleGateRecordFixtures.swift:StaleCounter:0"]
    }
}

@TLAModel
struct StaleCounter {
    private(set) var value = 0
    @Action mutating func reset() { value = 0 }
}
