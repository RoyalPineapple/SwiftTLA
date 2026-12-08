import Combine
import CoreBluetooth
import SwiftTLA

@MainActor
private struct PeripheralDriver: PeripheralEffects {
    let central: CBCentralManager
    let peripheral: CBPeripheral

    func openConnection() { central.connect(peripheral) }
    func closeConnection() { central.cancelPeripheralConnection(peripheral) }
    func discoverServices() { peripheral.discoverServices(nil) }
}

@MainActor
public final class Device: NSObject, ObservableObject, Identifiable, @preconcurrency CBPeripheralDelegate {
    public nonisolated let id: UUID
    let peripheral: CBPeripheral
    private let session: TransitionEffectSession<PeripheralModel.Machine, PeripheralModel.Action, PeripheralEffectsRequests>
    @Published public private(set) var services: [CBUUID] = []
    @Published public private(set) var diagnostic: String?

    init(peripheral: CBPeripheral, central: CBCentralManager) throws {
        id = peripheral.identifier
        self.peripheral = peripheral
        session = try PeripheralModel.Machine.makeMachine().connect { _ in
            PeripheralDriver(central: central, peripheral: peripheral)
        }
        super.init()
        peripheral.delegate = self
    }

    public var name: String { peripheral.name ?? "Unnamed device" }
    public var phase: PeripheralModel.Phase { session.machine.state.phase }
    public func isEnabled(_ action: PeripheralModel.Action) -> Bool {
        (try? session.machine.isEnabled(action)) == true
    }

    private func send(_ action: PeripheralModel.Action) throws {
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
        let action: PeripheralModel.Action = error == nil ? .finishDiscovery : .discoveryFailed
        do {
            guard try session.machine.isEnabled(action) else { return }
            try send(action)
            services = error == nil ? (peripheral.services ?? []).map(\.uuid) : []
            diagnostic = error?.localizedDescription
        } catch { diagnostic = error.localizedDescription }
    }
}
