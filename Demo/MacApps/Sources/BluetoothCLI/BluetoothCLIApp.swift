import Bluetooth
import BluetoothCentral
import Combine
import Foundation
import SwiftTLA

@main
struct BluetoothCLI {
    @MainActor static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--exercise") {
            var central = try BluetoothLink.Central(configuredWith: .init())
            for action: BluetoothLink.Central.Action in [.poweredOn, .startScan, .stopScan] {
                let requests = try central.send(action)
                print("\(action) → \(central.phase.rawValue)" + requested(requests.map { "\($0)" }))
            }
            var device = try BluetoothLink.Device(configuredWith: .init())
            for action: BluetoothLink.Device.Action in [.connect, .connected, .beginDiscovery, .finishDiscovery, .disconnect] {
                let requests = try device.send(action)
                print("\(action) → \(device.phase.rawValue)" + requested(requests.map { "\($0)" }))
            }
            // The two machines together. What one says to the other happens inside the same send; only the calls on
            // CoreBluetooth leave the model. Connect is enabled again once the device is disconnected.
            var link = try _CheckedSubject<BluetoothLink>(configuredWith: .init())
            let steps: [(String, _CheckedSubject<BluetoothLink>.Action)] = [
                ("central poweredOn", .poweredOn), ("device connect", .connect),
                ("device connected", .connected), ("central poweredOff", .poweredOff)
            ]
            for (name, action) in steps {
                let outputs = try link.send(action)
                let connect = try link.isEnabled(.connect) ? "enabled" : "disabled"
                print("\(name) → connect \(connect)" + requested(outputs.map(Self.name)))
            }
            return
        }

        let seconds = try duration(arguments)
        let bluetooth = try Bluetooth.open()
        try await bluetooth.ready()
        try bluetooth.startScan()
        print("Scanning for \(seconds) seconds…")
        let printer = Task {
            var seen = Set<UUID>()
            for await devices in bluetooth.$devices.values {
                for device in devices where seen.insert(device.id).inserted {
                    print("\(device.id)  \(device.name)")
                }
            }
        }
        defer { printer.cancel() }
        do { try await Task.sleep(for: .seconds(seconds)) }
        catch { if bluetooth.canStopScan { try bluetooth.stopScan() }; throw error }
        if bluetooth.canStopScan { try bluetooth.stopScan() }
    }

    private static func requested(_ requests: [String]) -> String {
        requests.isEmpty ? "" : " · requested " + requests.joined(separator: ", ")
    }

    /// The outputs that leave `BluetoothLink`: the calls on CoreBluetooth that its members ask for.
    private static func name(_ output: _CheckedSubject<BluetoothLink>.Output) -> String {
        switch output {
        case .startScanning: "startScanning"
        case .stopScanning: "stopScanning"
        case .openConnection: "openConnection"
        case .closeConnection: "closeConnection"
        case .discoverServices: "discoverServices"
        }
    }

    private static func duration(_ arguments: [String]) throws -> Double {
        guard !arguments.isEmpty else { return 10 }
        guard arguments.count == 2, arguments[0] == "--seconds",
              let value = Double(arguments[1]), value.isFinite, value > 0 else {
            throw Usage()
        }
        return value
    }

    private struct Usage: LocalizedError {
        var errorDescription: String? { "Usage: bluetooth-cli [--seconds N | --exercise]" }
    }
}
