import Combine
import CoreBluetooth

@MainActor
public final class Device: NSObject, ObservableObject, Identifiable, @preconcurrency CBPeripheralDelegate {
    public nonisolated let id: UUID
    let peripheral: CBPeripheral
    private let central: CBCentralManager
    @Published private var machine: PeripheralModel
    @Published public private(set) var services: [CBUUID] = []
    @Published public private(set) var diagnostic: String?

    init(peripheral: CBPeripheral, central: CBCentralManager) throws {
        id = peripheral.identifier
        self.peripheral = peripheral
        self.central = central
        machine = try PeripheralModel.makeMachine()
        super.init()
        peripheral.delegate = self
    }

    public var name: String { peripheral.name ?? "Unnamed device" }
    public var phase: PeripheralModel.Phase { machine.state.phase }
    public func isEnabled(_ action: PeripheralModel.Action) -> Bool {
        (try? machine.isEnabled(action)) == true
    }

    public func connect() throws {
        try machine.send(.connect)
        diagnostic = nil
        central.connect(peripheral)
    }

    public func disconnect() throws {
        try machine.send(.cancelConnection)
        central.cancelPeripheralConnection(peripheral)
    }

    func didConnect() throws {
        // A cancellation may already be on its way to CoreBluetooth.
        if try machine.isEnabled(.connected) { try machine.send(.connected) }
    }

    func didDisconnect() throws {
        if try machine.isEnabled(.disconnect) { try machine.send(.disconnect) }
        services.removeAll()
    }

    public func discoverServices() throws {
        try machine.send(.beginDiscovery)
        diagnostic = nil
        peripheral.discoverServices(nil)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let action: PeripheralModel.Action = error == nil ? .finishDiscovery : .discoveryFailed
        do {
            guard try machine.isEnabled(action) else { return }
            try machine.send(action)
            services = error == nil ? (peripheral.services ?? []).map(\.uuid) : []
            diagnostic = error?.localizedDescription
        } catch { diagnostic = error.localizedDescription }
    }
}
