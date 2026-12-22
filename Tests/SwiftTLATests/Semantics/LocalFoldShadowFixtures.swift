import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LocalFoldShadowModel {
    private(set) var input = 3
    private(set) var total = 0

    private static func iter(_ value: Int) -> Int {
        fatalError("The member helper is hidden by the local declaration")
    }

    private static func fold(_ value: Int) -> Int {
        func iter(_ value: Int) -> Int {
            guard value > 0 else { return 0 }
            return value + iter(value - 1)
        }
        return iter(value)
    }

    @Action mutating func fold() { total = Self.fold(input) }
}
