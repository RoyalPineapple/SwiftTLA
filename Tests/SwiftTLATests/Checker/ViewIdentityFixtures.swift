import SwiftTLA
import SwiftTLAMacros

/// `phase` alternates while `history` counts the steps. `quotient` selects the same phase in the export.
@TLAModel
struct ViewIdentityCounter {
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Action mutating func advance() throws {
        try #when(history < 2)
        phase = phase == 0 ? 1 : 0
        history += 1
    }

    @StateView var quotient: Int { phase }
}

extension ViewIdentityCounter {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("quotient", checking: [], view: "quotient")]
    }
}
