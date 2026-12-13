import Combine
import CoreBluetooth
import SwiftTLA

@MainActor
private struct PeripheralDriver: DeviceEffects {
    let central: CBCentralManager
    let peripheral: CBPeripheral
    /// Passes the request to the central's machine, which opens the connection or refuses.
    let link: @MainActor @Sendable (CBPeripheral) -> Void

    func requestLink() { link(peripheral) }
    func closeConnection() { central.cancelPeripheralConnection(peripheral) }
    func discoverServices() { peripheral.discoverServices(nil) }
}

@MainActor
public final class Device: NSObject, ObservableObject, Identifiable, @preconcurrency CBPeripheralDelegate {
    public nonisolated let id: UUID
    private let peripheral: CBPeripheral
    private let session: TransitionEffectSession<BluetoothLink.Device.Machine, BluetoothLink.Device.Action, DeviceEffectsRequests>
    @Published public private(set) var services: [CBUUID] = []
    @Published public private(set) var diagnostic: String?

    init(peripheral: CBPeripheral, central: CBCentralManager, requestLink: @escaping @MainActor @Sendable (CBPeripheral) -> Void) throws {
        id = peripheral.identifier
        self.peripheral = peripheral
        session = try BluetoothLink.Device.Machine.live().connect { _ in
            PeripheralDriver(central: central, peripheral: peripheral, link: requestLink)
        }
        super.init()
        peripheral.delegate = self
    }

    public var name: String { peripheral.name ?? "Unnamed device" }
    public var phase: BluetoothLink.Device.Phase { session.machine.state.phase }
    public func isEnabled(_ action: BluetoothLink.Device.Action) -> Bool {
        owns(peripheral) && (try? session.machine.isEnabled(action)) == true
    }

    func owns(_ source: CBPeripheral) -> Bool {
        Self.ownsCallback(from: source, delegate: source.delegate, peripheral: peripheral, owner: self)
    }

    static func ownsCallback(from source: AnyObject, delegate: AnyObject?, peripheral: AnyObject, owner: AnyObject) -> Bool {
        source === peripheral && delegate === owner
    }

    func retire() {
        session.close()
        if peripheral.delegate === self { peripheral.delegate = nil }
    }

    private func send(_ action: BluetoothLink.Device.Action) throws {
        guard owns(peripheral) else { throw CancellationError() }
        objectWillChange.send()
        try session.send(action)
    }

    public func connect() throws {
        try send(.connect)
        diagnostic = nil
    }

    public func disconnect() throws {
        try send(.cancelConnection)
    }

    func didConnect() throws {
        // A cancellation may already be on its way to CoreBluetooth.
        if try session.machine.isEnabled(.connected) { try send(.connected) }
    }

    func didDisconnect() throws {
        if try session.machine.isEnabled(.disconnect) { try send(.disconnect) }
        services.removeAll()
    }

    public func discoverServices() throws {
        try send(.beginDiscovery)
        diagnostic = nil
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard owns(peripheral), peripheral.state == .connected else { return }
        let action: BluetoothLink.Device.Action = error == nil ? .finishDiscovery : .discoveryFailed
        do {
            guard try session.machine.isEnabled(action) else { return }
            try send(action)
            services = error == nil ? (peripheral.services ?? []).map(\.uuid) : []
            diagnostic = error?.localizedDescription
        } catch { diagnostic = error.localizedDescription }
    }
}
