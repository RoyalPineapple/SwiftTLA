import SwiftTLA
import SwiftTLADeclarations

/// When a purchase may start. The check host reaches this rule only through the model it checks.
@TLALibrary
public enum SeatPolicy {
    public static func mayBegin(_ reserveFirst: Bool, _ nobodyIsPaying: Bool) -> Bool {
        !reserveFirst || nobodyIsPaying
    }
}
