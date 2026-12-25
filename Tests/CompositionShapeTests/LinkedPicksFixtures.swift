import SwiftTLA
import SwiftTLAMacros

/// A linked model whose action picks with `#oneOf`: each roll picks a face; `clear` sets it back to
/// zero, and a model rolls twice at most.
@TLAModel
struct LP_Dice {
    @Outputs enum Output: Hashable, Sendable { case rolled }
    private(set) var face = 0
    private(set) var rolls = 0
    @Action mutating func roll() throws {
        try #when(face == 0 && rolls < 2)
        let picked = try #oneOf([1, 2, 3])
        face = picked
        rolls += 1
        outputs.rolled()
    }
    @Action mutating func clear() throws {
        try #when(face != 0)
        face = 0
    }
}
