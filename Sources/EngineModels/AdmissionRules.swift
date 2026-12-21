import SwiftTLA
import SwiftTLADeclarations

/// Shared by the configured admission checks and the live candidate protocol.
@TLALibrary
package enum AdmissionRules {
    package static func temporalProbeRequired(excluded: Bool, collision: Bool) -> Bool { excluded || collision }
    package static func violation(failed: Bool, stopping: Bool) -> Bool { failed && stopping }
    package static func goal(reached: Bool, stopping: Bool) -> Bool { reached && stopping }
}
