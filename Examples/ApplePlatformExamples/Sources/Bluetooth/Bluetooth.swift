import Combine
import CoreBluetooth

extension BluetoothModel.Action {
    public init?(managerState: CBManagerState) {
        switch managerState {
        case .unknown: self = .unknown
        case .poweredOn: self = .poweredOn
        case .poweredOff: self = .poweredOff
        case .resetting: self = .resetting
        case .unsupported: self = .unsupported
        case .unauthorized: self = .unauthorized
        @unknown default: return nil
        }
    }
}

@MainActor
public final class Bluetooth: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    @Published private var machine: BluetoothModel
    @Published public private(set) var devices: [Device] = []
    @Published public private(set) var diagnostic: String?
    private var central: CBCentralManager!

    private init(machine: BluetoothModel) {
        self.machine = machine
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    public static func open() throws -> Bluetooth {
        try Bluetooth(machine: BluetoothModel.makeMachine())
    }

    public var phase: BluetoothModel.Phase { machine.state.phase }
    public var canStartScan: Bool { (try? machine.isEnabled(.startScan)) == true }
    public var canStopScan: Bool { (try? machine.isEnabled(.stopScan)) == true }

    public func ready() async throws {
        for await radio in $machine.values {
            if try radio.isEnabled(.startScan) { return }
            switch radio.state.phase {
            case .unknown, .resetting: continue
            default: throw BluetoothUnavailable(phase: radio.state.phase)
            }
        }
        throw CancellationError()
    }

    public func startScan() throws {
        try machine.send(.startScan)
        central.scanForPeripherals(withServices: nil)
    }

    public func stopScan() throws {
        try machine.send(.stopScan)
        central.stopScan()
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        do {
            if let action = BluetoothModel.Action(managerState: central.state), try machine.isEnabled(action) {
                try machine.send(action)
            }
            if central.state != .poweredOn {
                for device in devices { try device.didDisconnect() }
                devices.removeAll()
            }
            diagnostic = nil
        } catch { diagnostic = error.localizedDescription }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard canStopScan, !devices.contains(where: { $0.id == peripheral.identifier }) else { return }
        do { devices.append(try Device(peripheral: peripheral, central: central)) }
        catch { diagnostic = error.localizedDescription }
    }

    private func device(for peripheral: CBPeripheral) -> Device? {
        devices.first { $0.peripheral === peripheral }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        do { try device(for: peripheral)?.didConnect() }
        catch { diagnostic = error.localizedDescription }
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectionEnded(peripheral, error: error)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connectionEnded(peripheral, error: error)
    }

    private func connectionEnded(_ peripheral: CBPeripheral, error: Error?) {
        do { try device(for: peripheral)?.didDisconnect(); diagnostic = error?.localizedDescription }
        catch { diagnostic = error.localizedDescription }
    }
}

private struct BluetoothUnavailable: LocalizedError {
    let phase: BluetoothModel.Phase
    var errorDescription: String? { "Bluetooth is \(phase.rawValue)." }
}
