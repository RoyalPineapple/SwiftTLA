import Bluetooth
import BluetoothCentral
import SwiftUI

@main
struct BLEScannerApp: App {
    var body: some Scene {
        Window("Bluetooth Browser", id: "bluetooth") { BrowserWindow() }
    }
}

private struct BrowserWindow: View {
    @State private var bluetooth: Bluetooth?
    @State private var startupError: String?

    var body: some View {
        Group {
            if let bluetooth {
                ScannerView(bluetooth: bluetooth)
            } else if let startupError {
                Text(startupError)
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: 500, minHeight: 340)
        .task {
            guard bluetooth == nil else { return }
            do { bluetooth = try Bluetooth.open() }
            catch { startupError = error.localizedDescription }
        }
    }
}

private struct ScannerView: View {
    @ObservedObject var bluetooth: Bluetooth
    @State private var commandError: String?

    private var radioStatus: String {
        switch bluetooth.phase {
        case .unknown: "Waiting for Bluetooth…"
        case .resetting: "Resetting radio…"
        case .unsupported: "Bluetooth unavailable"
        case .unauthorized: "Bluetooth access denied"
        case .poweredOff: "Bluetooth is off"
        case .poweredOn: "Ready to scan"
        case .scanning: "Scanning…"
        }
    }

    var body: some View {
        List(bluetooth.devices) { device in
            DeviceRow(device: device)
        }
        .overlay {
            if bluetooth.devices.isEmpty {
                ContentUnavailableView(bluetooth.canStopScan ? "Searching for devices" : "No devices discovered",
                                       systemImage: "antenna.radiowaves.left.and.right")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let message = commandError ?? bluetooth.diagnostic {
                Text(message).foregroundStyle(.red).padding()
            }
        }
        // The radio's state is the window's subtitle. A toolbar item is drawn as a control, so text there reads as a button.
        .navigationSubtitle(radioStatus)
        .toolbar {
            Button(bluetooth.canStopScan ? "Stop Scan" : "Scan") {
                do {
                    if bluetooth.canStopScan { try bluetooth.stopScan() }
                    else { try bluetooth.startScan() }
                    commandError = nil
                } catch { commandError = error.localizedDescription }
            }
            .disabled(!bluetooth.canStartScan && !bluetooth.canStopScan)
        }
    }
}

private struct DeviceRow: View {
    @ObservedObject var device: Device
    @State private var commandError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(device.name).font(.headline)
                Spacer()
                Text(device.phase.rawValue.capitalized).foregroundStyle(.secondary)
            }
            Text(device.id.uuidString).font(.caption.monospaced()).textSelection(.enabled)
            HStack {
                Button("Connect") { perform(device.connect) }.disabled(!device.isEnabled(.connect))
                Button("Discover Services") { perform(device.discoverServices) }.disabled(!device.isEnabled(.beginDiscovery))
                Button("Disconnect") { perform(device.disconnect) }.disabled(!device.isEnabled(.cancelConnection))
            }
            .buttonStyle(.bordered)
            if device.phase == .ready {
                Text(device.services.isEmpty ? "No services found" : device.services.map(\.uuidString).joined(separator: ", "))
                    .textSelection(.enabled)
            }
            if let message = commandError ?? device.diagnostic { Text(message).foregroundStyle(.red) }
        }
        .padding(.vertical, 4)
    }

    private func perform(_ command: () throws -> Void) {
        do { try command(); commandError = nil }
        catch { commandError = error.localizedDescription }
    }
}
