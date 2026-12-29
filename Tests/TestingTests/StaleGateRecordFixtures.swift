@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

// A prior generation for this file and declaration with digest 0 must not authorize today's code.
extension SwiftTLAGateRecord {
    fileprivate var _swiftTLAFacts_s5377696674544c4154657374696e675465737473_s5374616c65476174655265636f726446697874757265732e73776966743a5374616c65436f756e7465723a30: Facts {
        (("StaleCounter", "0"), ValueSymmetryRecord(enums: [], texts: []))
    }
}

@TLAModel
struct StaleCounter {
    private(set) var value = 0
    @Action mutating func reset() { value = 0 }
}
