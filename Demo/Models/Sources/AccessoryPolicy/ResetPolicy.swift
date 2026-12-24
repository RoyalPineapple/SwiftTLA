import SwiftTLA
import SwiftTLADeclarations

/// Apply this rule once both outboxes have drained.
@TLALibrary
public enum ResetPolicy {
    public static func accepts(_ connected: Bool, _ powered: Bool) -> Bool {
        !connected || powered
    }
}
