import SwiftTLA
import SwiftTLADeclarations

/// The rule the app and the model share: a connected accessory needs a powered hub.
/// It lives in its own module so the app's view and the checked model call the same function.
@TLALibrary
public enum ResetPolicy {
    public static func accepts(connected: Bool, powered: Bool) -> Bool {
        !connected || powered
    }
}
