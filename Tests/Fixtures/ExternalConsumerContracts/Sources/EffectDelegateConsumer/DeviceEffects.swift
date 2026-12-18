import SwiftTLA
import SwiftTLAMacros

@MainActor
@Effects
public protocol DeviceEffects: Sendable {
    func stopWriter(attempt: Int)
    func mark(name: String, enabled: Bool)
    func flush()
}

@Effects
public enum DeviceCommand: Hashable, Sendable {
    case stopWriter(attempt: Int)
    case mark(name: String, enabled: Bool)
    case flush
}
