import SwiftTLA
import SwiftUI

@MainActor
public struct TicketOfficeView: View {
    @State private var demo = TicketOfficeDemo()
    @State private var problem: String?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Label("The last ticket", systemImage: "ticket.fill").font(.largeTitle.bold())
                    Spacer()
                    Button("Start over", systemImage: "arrow.counterclockwise") {
                        Task { await reset(demo.reserveFirst) }
                    }
                    .disabled(demo.busy)
                }
                policy
                if let state = demo.display?.state {
                    seat(state)
                    HStack(alignment: .top, spacing: 14) {
                        buyerPanel(1, state: state)
                        buyerPanel(2, state: state)
                    }
                    if case .counterexample(let witness) = demo.report?.outcome {
                        replayControls(steps: witness.transitions.count)
                    } else if let action = demo.lastAction {
                        Label(title(action), systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(.secondary)
                    }
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                }
                Divider()
                Text("Checker · from an empty office").font(.title2.bold())
                if let report = demo.report { checkResult(report) }
            }
            .padding(26)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 610, minHeight: 540)
        .task { if demo.display == nil { await reset(demo.reserveFirst) } }
    }

    private var policy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Booking policy", selection: Binding(
                get: { demo.reserveFirst },
                set: { choice in Task { await reset(choice) } }
            )) {
                Text("No reservation").tag(false)
                Text("Reserve before payment").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(demo.busy)
            Text("Switching policies starts over and reruns the checker.")
                .font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text("TicketOffice.Configuration(reserveFirst: " + (demo.reserveFirst ? "true" : "false") + ")")
                    .foregroundStyle(Color.accentColor)
                Text("Guard(!config.reserveFirst || state.pending.isEmpty)")
                Text(demo.reserveFirst ? "→ Guard(state.pending.isEmpty)" : "→ Guard(true)")
                    .bold()
            }
            .font(.system(.body, design: .monospaced))
            .textSelection(.enabled)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text(demo.reserveFirst
                 ? "The first buyer holds A1 while paying. Decline to release it, or approve to sell it."
                 : "Start both purchases before approving either. Both buyers can pay for A1.")
        }
    }

    private func seat(_ state: TicketOffice.State) -> some View {
        HStack(spacing: 16) {
            Image(systemName: "chair.lounge.fill").font(.title)
            Text("A1").font(.title2.bold().monospacedDigit())
            Divider()
            if state.booked.count > 1 {
                Label("Double booked · \(names(state.booked))", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else if let owner = state.booked.first {
                Text("Sold to \(name(owner))")
            } else if !demo.reserveFirst && !state.pending.isEmpty {
                Text("Unreserved · paying: \(names(state.pending))")
            } else if let holder = state.pending.first {
                Text("Reserved for \(name(holder))")
            } else {
                Text("Available")
            }
            Spacer()
        }
        .font(.headline)
        .padding(16)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private func buyerPanel(_ buyer: Int, state: TicketOffice.State) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(name(buyer)).font(.title2.bold())
                    Spacer()
                    if state.booked.contains(buyer) {
                        Label("Booked", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else if state.pending.contains(buyer) {
                        Label("Paying", systemImage: "creditcard")
                    }
                }
                Button("Start purchase") { submit(.begin(buyer: buyer)) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!demo.isEnabled(.begin(buyer: buyer)))
                HStack {
                    Button("Approve") { submit(.approve(buyer: buyer)) }
                        .disabled(!demo.isEnabled(.approve(buyer: buyer)))
                    Button("Decline") { submit(.decline(buyer: buyer)) }
                        .disabled(!demo.isEnabled(.decline(buyer: buyer)))
                }
            }
            .padding(10)
        }
    }

    private func reset(_ reserveFirst: Bool) async {
        problem = nil
        do { try await demo.reset(reserveFirst: reserveFirst) }
        catch { problem = String(describing: error) }
    }

    private func submit(_ action: TicketOffice.Action) {
        Task {
            problem = nil
            do { try await demo.send(action) }
            catch { problem = String(describing: error) }
        }
    }

    private func replayControls(steps: Int) -> some View {
        HStack(spacing: 12) {
            if let action = demo.nextReplayAction {
                Button(demo.traceIndex == 0 ? "Replay counterexample" : "Next step",
                       systemImage: "forward.end.fill") { submit(action) }
                    .buttonStyle(.borderedProminent)
                Text("Next · \(title(action))")
            } else {
                Button("Restart replay", systemImage: "arrow.counterclockwise") {
                    Task { await reset(demo.reserveFirst) }
                }
                Text(demo.traceIndex == nil ? "You took a different path." : "Replay complete")
            }
            Spacer()
            if let index = demo.traceIndex {
                Text("Step \(index) of \(steps)").monospacedDigit()
            }
        }
        .disabled(demo.busy)
    }

    private func checkResult(_ report: NativeCheckReport<TicketOffice.Machine>) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("At most one buyer holds a ticket").font(.headline)
                switch report.outcome {
                case .counterexample(let witness):
                    let transitions = witness.transitions
                    Label("Double booking found", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 7) {
                        GridRow {
                            Text("Checker trace")
                            Text("Paying")
                            Text("Booked")
                        }.font(.headline)
                        if let start = transitions.initialSnapshot {
                            traceRow(index: 0, label: "Start", snapshot: start)
                        }
                        ForEach(transitions) { step in
                            traceRow(index: step.id, label: step.action.map(title) ?? "—", snapshot: step.after)
                        }
                    }
                case .exhausted(let graph):
                    if report.propertyResults[.oneSeat]?.observed == .satisfied {
                        Label("No double bookings across \(graph.transitions.count) reachable states",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Text("Search finished without a passing verdict.")
                    }
                case .incomplete:
                    Text("Search stopped early. The result is inconclusive.")
                }
                DisclosureGroup("Full checker report") {
                    Text(report.description)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    private func traceRow(index: Int, label: String, snapshot: TicketOffice.Machine.Snapshot) -> some View {
        let isSelected = demo.traceIndex == index
        return GridRow {
            HStack {
                Image(systemName: "arrow.right")
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(label)
            }
            Text(names(snapshot.state.pending))
            Text(names(snapshot.state.booked))
        }
        .fontWeight(isSelected ? .bold : .regular)
        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func title(_ action: TicketOffice.Action) -> String {
        switch action {
        case .begin(let buyer): return name(buyer) + " starts"
        case .approve(let buyer): return name(buyer) + " pays"
        case .decline(let buyer): return name(buyer) + " declined"
        }
    }

    private func name(_ buyer: Int) -> String { buyer == 1 ? "Alice" : "Bob" }

    private func names(_ buyers: Set<Int>) -> String {
        buyers.isEmpty ? "—" : buyers.sorted().map(name).joined(separator: ", ")
    }
}
