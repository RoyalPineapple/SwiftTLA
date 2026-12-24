import Bluetooth
import Combine
import CoreBluetooth
import SwiftTLA

// The central's adapter: turns `CBCentralManager` callbacks into actions on the central's machine, carries out its
// outputs, and keeps one `Device` for each peripheral found.

extension BluetoothLink.Central.Action {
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

/// What the central's effects need from the devices. The session is made before `self` exists.
@MainActor
private final class DeviceLinks {
    /// The peripheral whose request the central is answering.
    var asking: CBPeripheral?
    var connectionsLost: @MainActor () -> Void = {}
}

// One central serves many devices, and the checked model `BluetoothLink` holds one device.
// So this class still passes the two wired messages by hand, once for each device:
// a device's `requestLink` arrives here as `linkRequested`, and `connectionsLost` reaches every device.
@MainActor
public final class Bluetooth: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    private let session: MachineSession<BluetoothLink.Central.Machine>
    private let radioUpdates = CurrentValueSubject<Void, Never>(())
    @Published public private(set) var devices: [Device] = []
    @Published public private(set) var diagnostic: String?
    private let central: CBCentralManager
    private let links: DeviceLinks

    private init(machine: BluetoothLink.Central.Machine) {
        let manager = CBCentralManager(delegate: nil, queue: .main)
        let links = DeviceLinks()
        self.links = links
        central = manager
        session = machine.connect { effect, _ in
            switch effect {
            case .startScanning: manager.scanForPeripherals(withServices: nil)
            case .stopScanning: manager.stopScan()
            case .openConnection:
                if let peripheral = links.asking { manager.connect(peripheral) }
            // A handler does not send: a device's own send may be what led here. The devices hear it next.
            case .connectionsLost: Task { @MainActor in links.connectionsLost() }
            }
        }
        super.init()
        manager.delegate = self
        links.connectionsLost = { [weak self] in self?.connectionsLost() }
    }

    public static func open() throws -> Bluetooth {
        try Bluetooth(machine: BluetoothLink.Central.Machine.live())
    }

    public var phase: BluetoothLink.Central.Phase { session.machine.state.phase }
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

    private func send(_ action: BluetoothLink.Central.Action) throws {
        objectWillChange.send()
        try session.send(action)
        radioUpdates.send(())
    }

    /// A device asks for a connection. The central opens it, or refuses with `connectionsLost`.
    private func linkRequested(by peripheral: CBPeripheral) {
        links.asking = peripheral
        defer { links.asking = nil }
        do { try send(.linkRequested) }
        catch { diagnostic = error.localizedDescription }
    }

    /// The central's `connectionsLost`. A device that is already disconnected drops it.
    private func connectionsLost() {
        do { for device in devices { try device.didDisconnect() } }
        catch { diagnostic = error.localizedDescription }
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        do {
            // A step that leaves the powered phases issues `connectionsLost`, which disconnects the devices.
            if let action = BluetoothLink.Central.Action(managerState: central.state), try session.machine.isEnabled(action) {
                try send(action)
            }
            if central.state != .poweredOn {
                for device in devices { device.retire() }
                devices.removeAll()
            }
            diagnostic = nil
        } catch { diagnostic = error.localizedDescription }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, canStopScan,
              !devices.contains(where: { $0.id == peripheral.identifier }) else { return }
        do {
            devices.append(try Device(peripheral: peripheral, central: central) { [weak self] peripheral in
                self?.linkRequested(by: peripheral)
            })
        }
        catch { diagnostic = error.localizedDescription }
    }

    private func device(for peripheral: CBPeripheral) -> Device? {
        devices.first { $0.owns(peripheral) }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral.state == .connected,
              let device = device(for: peripheral) else { return }
        do { try device.didConnect() }
        catch { diagnostic = error.localizedDescription }
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectionEnded(central, peripheral: peripheral, error: error)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connectionEnded(central, peripheral: peripheral, error: error)
    }

    private func connectionEnded(_ central: CBCentralManager, peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, peripheral.state == .disconnected,
              let device = device(for: peripheral) else { return }
        do {
            try device.didDisconnect()
            diagnostic = error?.localizedDescription
        }
        catch { diagnostic = error.localizedDescription }
    }
}

private struct BluetoothUnavailable: LocalizedError {
    let phase: BluetoothLink.Central.Phase
    var errorDescription: String? { "Bluetooth is \(phase.rawValue)." }
}
