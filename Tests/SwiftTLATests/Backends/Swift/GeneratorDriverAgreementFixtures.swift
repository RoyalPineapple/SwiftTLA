import SwiftTLA
import SwiftTLAMacros

/// A public State with initializers. Its macro moves each default into a helper in the defining module.
@TLAModel
public struct PublicStateDefaults {
    public var count: Int = 1 + 1
    public var open: Bool = !false

    @Action("grow") mutating func grow() { count += 1 }
    @Constraint var admitted: Bool { count < 4 }
}
