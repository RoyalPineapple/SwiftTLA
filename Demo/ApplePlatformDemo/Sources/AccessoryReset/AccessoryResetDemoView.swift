import SwiftTLA
import SwiftUI

/// Drive a hub and an accessory, and see when the shared reset policy fails.
@MainActor
public struct AccessoryResetDemoView: View {
    @State private var demo = Result { try AccessoryResetDemo() }
    @State private var message: String?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Accessory reset").font(.title2.bold())
                    Spacer()
                    Button("Start over") {
                        demo = Result { try AccessoryResetDemo() }
                        message = nil
                    }
                }

                switch demo {
                case .success(let session):
                    pair(session)
                    controls(session)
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

    @ViewBuilder
    private func pair(_ session: AccessoryResetDemo) -> some View {
        if let state = try? session.pair, let accepted = try? session.policyAccepts {
            GroupBox("Current state") {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Hub", value: state.hub.powered ? "Powered" : "Off")
                    LabeledContent("Accessory", value: state.accessory.connected ? "Connected" : "Disconnected")
                    LabeledContent("Reset notice", value: state.hub.sendsResetNotice ? "Installed" : "Missing")
                    LabeledContent("Reset policy", value: accepted ? "Accepted" : "Connected without power")
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func controls(_ session: AccessoryResetDemo) -> some View {
        HStack {
            Button("Power on hub") { send(.powerOn) }
                .disabled(!session.canSend(.powerOn))
            Button("Reset hub") { send(.reset) }
                .disabled(!session.canSend(.reset))
            Button("Connect accessory") { send(.connect) }
                .disabled(!session.canSend(.connect))
            Button("Install reset notice") { send(.installResetNotice) }
                .disabled(!session.canSend(.installResetNotice))
        }
    }

    private func send(_ action: AccessoryResetDemo.Machine.Action) {
        guard case .success(var next) = demo else { return }
        do {
            try next.send(action)
            message = nil
        } catch {
            message = "Sending \(action) failed. \(error.localizedDescription)"
        }
        // A send keeps every step it took, also when a later one throws.
        demo = .success(next)
    }
}
