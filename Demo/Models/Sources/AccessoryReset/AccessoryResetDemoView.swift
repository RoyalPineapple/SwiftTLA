import SwiftTLA
import SwiftUI

/// Drive a hub and an accessory, and see when the shared reset policy fails.
@MainActor
public struct AccessoryResetDemoView: View {
    @State private var demo = Result { try AccessoryResetPair(configuredWith: .init()) }
    @State private var message: String?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Accessory reset").font(.title2.bold())
                    Spacer()
                    Button("Start over") {
                        demo = Result { try AccessoryResetPair(configuredWith: .init()) }
                        message = nil
                    }
                }

                switch demo {
                case .success(let state):
                    pair(state)
                    controls(state)
                    if let message {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                case .failure(let error):
                    ContentUnavailableView("Could not start the hub and accessory", systemImage: "exclamationmark.triangle",
                                           description: Text(error.localizedDescription))
                }
            }
            .padding(24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private func pair(_ state: AccessoryResetPair) -> some View {
        GroupBox("Current state") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Hub", value: state.hub.powered ? "Powered" : "Off")
                LabeledContent("Accessory", value: state.accessory.connected ? "Connected" : "Disconnected")
                LabeledContent("Reset notice", value: state.hub.sendsResetNotice ? "Installed" : "Missing")
                LabeledContent("Reset policy", value: state.policyAccepts ? "Accepted" : "Connected without power")
            }
            .padding(.vertical, 4)
        }
    }

    private func controls(_ state: AccessoryResetPair) -> some View {
        HStack {
            Button("Power on hub") { send("powerOn") { try $0.send(.powerOn) } }
                .disabled((try? state.isEnabled(.powerOn)) != true)
            Button("Reset hub") { send("reset") { try $0.send(.reset) } }
                .disabled((try? state.isEnabled(.reset)) != true)
            Button("Connect accessory") { send("connect") { try $0.send(.connect) } }
                .disabled((try? state.isEnabled(.connect)) != true)
            Button("Install reset notice") { send("installResetNotice") { try $0.send(.installResetNotice) } }
                .disabled((try? state.isEnabled(.installResetNotice)) != true)
        }
    }

    private func send(_ action: String, _ apply: (inout AccessoryResetPair) throws -> Void) {
        guard case .success(var next) = demo else { return }
        do {
            try apply(&next)
            message = nil
        } catch {
            message = "Sending \(action) failed. \(error.localizedDescription)"
        }
        // A send keeps every step it took, also when a later one throws.
        demo = .success(next)
    }
}
