import SwiftTLA
import SwiftTLAMacros

@Outputs
public enum DeviceCommand: Hashable, Sendable {
    case stopWriter(attempt: Int)
    case mark(name: String, enabled: Bool)
    case flush
}
