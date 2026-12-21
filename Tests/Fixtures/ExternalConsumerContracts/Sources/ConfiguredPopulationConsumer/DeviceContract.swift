import SwiftTLA
import SwiftTLAMacros

@TLAName("Devices") @TLAModel
struct DeviceContract {
    enum DeviceID: String, CaseIterable, FiniteTLAValueDomain {
        case east, west
        static var defaultValue: Self { .east }
        static let finiteValues = allCases
    }

    @In(Set<Set<DeviceID>>([[.east], [.west], [.east, .west]])) let devices: Set<DeviceID>
    private(set) var phase: TotalMap<DeviceID, Int>

    init(devices: Set<DeviceID>) {
        self.devices = devices
        phase = TotalMap(keys: devices, repeating: 0)
    }

    @TLAName("advance") @Process
    private static func advanceDevices(@In(\Self.devices) device: DeviceID) async throws {
        while true { try await advance(device) }
    }

    @TLAName("advance") @Step private mutating func advance(_ device: DeviceID) {
        phase[device] += 1
    }

    @TLAName("NonnegativePhase") @Invariant var nonnegativePhase: Bool {
        devices.allSatisfy { device in phase[device] >= 0 }
    }
}
