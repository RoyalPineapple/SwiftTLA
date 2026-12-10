import Bluetooth
import Combine
import Foundation

@main
struct BluetoothCLI {
    @MainActor static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--exercise") {
            var central = try BluetoothLink.Central.Machine.makeMachine()
            for action: BluetoothLink.Central.Action in [.poweredOn, .startScan, .stopScan] {
                try central.send(action)
                let requests = try central.describeEffects(arrivingAt: central.snapshot)
                print("\(action) → \(central.state.phase.rawValue)" + (requests.isEmpty ? "" : " · requested " + requests.joined(separator: ", ")))
            }
            var device = try BluetoothLink.Device.Machine.makeMachine()
            for action: BluetoothLink.Device.Action in [.connect, .connected, .beginDiscovery, .finishDiscovery, .disconnect] {
                try device.send(action)
                let requests = try device.describeEffects(arrivingAt: device.snapshot)
                print("\(action) → \(device.state.phase.rawValue)" + (requests.isEmpty ? "" : " · requested " + requests.joined(separator: ", ")))
            }
            // The two machines together. One send also delivers the messages between them.
            var link = try BluetoothLink.Machine.makeMachine()
            let steps: [(String, BluetoothLink.Action)] = [
                ("central poweredOn", .central(.poweredOn)), ("device connect", .device(.connect)),
                ("device connected", .device(.connected)), ("central poweredOff", .central(.poweredOff))
            ]
            for (name, action) in steps {
                try link.send(action)
                print("\(name) → central \(link.state.central.phase.rawValue) · device \(link.state.device.phase.rawValue)")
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
