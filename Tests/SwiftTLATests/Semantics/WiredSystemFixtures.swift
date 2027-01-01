@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

/// The source of a small model with members, for its diagnostics. `models`, `stored` and `body` replace the defaults.
enum WiredSystemSourceFixture {
    static let phone = """
        @TLAModel
        struct Phone {
            @Outputs enum Output: Hashable, Sendable { case pairRequest }
            fileprivate(set) var waiting = false
            @Action mutating func tapPair() throws {
                try #when(!waiting)
                waiting = true
                outputs.pairRequest()
            }
            @Action mutating func paired() throws {
                assert(waiting)
                waiting = false
            }
        }
        """

    static let device = """
        @TLAModel
        struct Device {
            @Outputs enum Output: Hashable, Sendable { case accepted }
            fileprivate(set) var checking = false
            @Action mutating func pairRequested() throws {
                assert(!checking)
                checking = true
                outputs.accepted()
            }
        }
        """

    static let logger = """
        @TLAModel
        struct Logger {
            fileprivate(set) var last = 0
            @Action mutating func record(@In(1...2) value: Int) { last = value }
        }
        """

    static let stored = """
        @Owned private(set) var phone = Phone()
        @Owned private(set) var device = Device()
        """

    /// The phone's input, and an `@Outputs` method for each member: the phone's request reaches the device, the
    /// device's answer the phone. The input says no before the phone changes, so the deliveries after it cannot:
    /// a member asserts what its caller guarantees.
    static let tapPair = """
        @Action mutating func tapPair() throws { try #when(!device.checking); try phone.tapPair() }
        """

    static let phoneSaid = """
        @Outputs(of: \\Self.phone)
        private mutating func phoneSaid(_ output: Phone.Output) throws {
            switch output {
            case .pairRequest: try device.pairRequested()
            }
        }
        """

    static let deviceSaid = """
        @Outputs(of: \\Self.device)
        private mutating func deviceSaid(_ output: Device.Output) throws {
            switch output {
            case .accepted: try phone.paired()
            }
        }
        """

    static let body = [tapPair, phoneSaid, deviceSaid].joined(separator: "\n")

    /// The same with the device linked: the request waits at its door, its answer on the wire to `deviceSaid`.
    static func linkedStored(capacity: String? = nil) -> String {
        """
        @Owned private(set) var phone = Phone()
        @Linked\(capacity.map { "(capacity: " + $0 + ")" } ?? "") var device = Device()
        """
    }

    static let linkedBody = """
        @Action mutating func tapPair() throws { try phone.tapPair() }
        @Outputs(of: \\Self.phone)
        private mutating func phoneSaid(_ output: Phone.Output) throws {
            switch output {
            case .pairRequest: try $device.send(.pairRequested)
            }
        }
        @Outputs(of: \\Self.$device)
        private mutating func deviceSaid(_ output: Device.Output) throws {
            switch output {
            case .accepted: try phone.paired()
            }
        }
        """

    /// `models` are declared inside the model, `outside` beside it.
    static func source(models: [String] = [phone, device], outside: [String] = [], stored: String = stored,
                       body: String = body, extra: String = "") -> String {
        """
        import SwiftTLA
        import SwiftTLAMacros

        \(outside.joined(separator: "\n\n"))

        @TLAModel
        struct Linked {
            \(models.joined(separator: "\n"))

            \(stored)

            \(body)

            \(extra)
        }
        """
    }
}
