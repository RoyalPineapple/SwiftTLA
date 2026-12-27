import SwiftTLA
import SwiftTLAMacros

/// A counter that climbs to 4. `small` fails at 2 and `bounded` at 3, one step deeper.
@TLAModel
struct ExpectedFailureClimber {
    private(set) var count = 0

    @Action mutating func climb() throws {
        try #when(count < 4)
        count += 1
    }

    @Invariant var small: Bool { count < 2 }
    @Invariant var bounded: Bool { count <= 2 }
}
