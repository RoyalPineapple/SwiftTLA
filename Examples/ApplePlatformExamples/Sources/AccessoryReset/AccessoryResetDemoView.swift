import SwiftTLA
import SwiftUI

/// Explore and repair a missed reset notice in the generated accessory pair.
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
                    if let report = session.lastCheck {
                        checkResult(report)
                    }
                case .failure(let error):
                    ContentUnavailableView("Could not start the pair", systemImage: "exclamationmark.triangle",
                                           description: Text(error.localizedDescription))
                }
            }
            .padding(24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private func pair(_ session: AccessoryResetDemo) -> some View {
        let state = session.machine.state
        return GroupBox("Current state") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Hub", value: state.hub.powered ? "Powered" : "Off")
                LabeledContent("Accessory", value: state.accessory.connected ? "Connected" : "Disconnected")
                LabeledContent("Reset notice", value: state.hub.sendsResetNotice ? "Installed" : "Missing")
            }
            .padding(.vertical, 4)
        }
    }

    private func controls(_ session: AccessoryResetDemo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Check safety") { run { try $0.check() } }
                    .buttonStyle(.borderedProminent)
                Button("Replay failure") { run { try $0.replayFailure() } }
                    .disabled(!session.canReplay)
            }
            HStack {
                Button("Install reset notice") { send(.hub(.installResetNotice)) }
                    .disabled(!session.canInstallResetNotice)
                Button("Try connecting") { send(.accessory(.connect)) }
            }
        }
    }

    private func checkResult(_ report: AccessoryResetDemo.Report) -> some View {
        GroupBox("Last check") {
            VStack(alignment: .leading, spacing: 8) {
                if case .counterexample(let witness) = report.outcome,
                   let location = witness.invariantLocation(for: .AccessoryNeedsPower) {
                    LabeledContent("Invariant source", value: location.description)
                        .textSelection(.enabled)
                }
                Text(report.description)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
        }
    }

    private func send(_ action: AccessoryResetDemo.Machine.Action) {
        run(sending: action) { try $0.send(action) }
    }

    private func run(sending action: AccessoryResetDemo.Machine.Action? = nil,
                     _ operation: (inout AccessoryResetDemo) throws -> Void) {
        guard case .success(var next) = demo else { return }
        do {
            try operation(&next)
            demo = .success(next)
            message = nil
        } catch {
            message = AccessoryResetDemo.failureMessage(error, sending: action)
        }
    }
}
