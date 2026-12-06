import Combine
import CoreBluetooth
import SwiftTLA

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
    private let session: TransitionEffectSession<BluetoothModel.Machine, BluetoothModel.Action, ScanEffectRequests>
    private let radioUpdates = CurrentValueSubject<Void, Never>(())
    @Published public private(set) var devices: [Device] = []
    @Published public private(set) var diagnostic: String?
    private let central: CBCentralManager

    private init(machine: BluetoothModel.Machine) {
        let manager = CBCentralManager(delegate: nil, queue: .main)
        central = manager
        session = machine.connect { _ in
            { effect in
                switch effect {
                case .startScanning: manager.scanForPeripherals(withServices: nil)
                case .stopScanning: manager.stopScan()
                }
            }
        }
        super.init()
        manager.delegate = self
    }

    public static func open() throws -> Bluetooth {
        try Bluetooth(machine: BluetoothModel.Machine.makeMachine())
    }

    public var phase: BluetoothModel.Phase { session.machine.state.phase }
    public var canStartScan: Bool { (try? session.machine.isEnabled(.startScan)) == true }
    public var canStopScan: Bool { (try? session.machine.isEnabled(.stopScan)) == true }

    public func ready() async throws {
        for await _ in radioUpdates.values {
            let radio = session.machine
            if try radio.isEnabled(.startScan) { return }
            switch radio.state.phase {
            case .unknown, .resetting: continue
            default: throw BluetoothUnavailable(phase: radio.state.phase)
            }
        }
        throw CancellationError()
    }

    public func startScan() throws {
        try send(.startScan)
    }

    public func stopScan() throws {
        try send(.stopScan)
    }

    private func send(_ action: BluetoothModel.Action) throws {
        objectWillChange.send()
        try session.send(action)
        radioUpdates.send(())
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        do {
            if let action = BluetoothModel.Action(managerState: central.state), try session.machine.isEnabled(action) {
                try send(action)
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
