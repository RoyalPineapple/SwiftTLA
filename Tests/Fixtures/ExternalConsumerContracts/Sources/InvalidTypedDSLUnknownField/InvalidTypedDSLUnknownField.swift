import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidTypedDSLUnknownField {
    enum CarID: String, FiniteTLAValueDomain { case one }
    struct Car: Hashable, Sendable { var floor: Int }

    private(set) var cars: [CarID: Car] = [CarID.one: Car(floor: 0)]

    @Action("advance") mutating func advance() {
        cars[.one]!.person = 2
    }
}
