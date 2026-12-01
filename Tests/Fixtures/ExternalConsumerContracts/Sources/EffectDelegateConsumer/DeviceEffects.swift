import SwiftTLA
import SwiftTLAMacros

@MainActor
@TLAEffects
public protocol DeviceEffects: Sendable {
    func stopWriter(attempt: Int)
    func mark(name: String, enabled: Bool)
    func flush()
}
