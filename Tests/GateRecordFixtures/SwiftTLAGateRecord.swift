// This basename also checks that the plugin can add a record alongside a file named like its usual output.
import SwiftTLA
import SwiftTLAMacros

@TLAName("RenamedCounter") @TLAModel
package struct RecordedCounter {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }
}

@TLAModel
private struct PrivateCounter {
    private(set) var value = 0

    @Action mutating func reset() { value = 0 }
}

package var privateCounterIsRecorded: Bool { PrivateCounter._swiftTLAValueSymmetry != nil }
