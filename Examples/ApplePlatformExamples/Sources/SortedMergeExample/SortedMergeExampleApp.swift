import MergeAlgorithm
import SwiftUI

@main
struct SortedMergeExampleApp: App {
    var body: some Scene {
        WindowGroup("Sorted Merge") { MergeWindow() }
    }
}

/// One editable input list. A large generated list stays an array; its text is never built.
private struct MergeInput {
    var text: String
    var generated: [Int]?

    /// The integers in the list, or nil when the text has something that is not an integer.
    var values: [Int]? {
        if let generated { return generated }
        var values: [Int] = []
        for field in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            guard let value = Int(field) else { return nil }
            values.append(value)
        }
        return values
    }

    static func random(count: Int) -> MergeInput {
        var generator = SystemRandomNumberGenerator()
        let values = MergeSession.randomList(count: count, using: &generator)
        return count <= 20
            ? MergeInput(text: values.map(String.init).joined(separator: ", "))
            : MergeInput(text: "", generated: values)
    }
}

/// The first values of a list, and its length when it is long.
private func summary(of values: [Int]) -> String {
    let shown = values.prefix(20).map(String.init).joined(separator: ", ")
    return values.count > 20 ? "\(shown), … (\(values.count) values)" : "[\(shown)]"
}

private func describe(_ state: SortedMerge.State) -> String {
    "left taken \(state.leftTaken) · right taken \(state.rightTaken) · candidate \(state.candidate) · merged \(summary(of: state.merged))"
}

private struct MergeWindow: View {
    @StateObject private var session = MergeSession()
    @State private var left = MergeInput(text: "1, 3, 3, 5, 8")
    @State private var right = MergeInput(text: "2, 3, 8, 9")
    /// The lists the session's machine was built from. An edit makes the next step start again.
    @State private var loaded: [[Int]]?

    private var inputs: [[Int]]? {
        guard let left = left.values, let right = right.values else { return nil }
        return [left, right]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InputRow(title: "Left", input: $left)
            InputRow(title: "Right", input: $right)
            controls
            if inputs == nil {
                Text("Enter integers separated by commas or spaces.").foregroundStyle(.red)
            }
            Divider()
            result
            StepList(steps: session.steps)
        }
        .padding()
        .frame(minWidth: 560, minHeight: 420, alignment: .topLeading)
    }

    private var controls: some View {
        HStack {
            Button("Run") {
                guard let inputs else { return }
                load(inputs)
                Task { await session.run() }
            }
            .disabled(inputs == nil || session.status == .running)
            Button("Step") {
                guard let inputs else { return }
                if loaded != inputs || !(session.status == .ready || session.status == .stepping) { load(inputs) }
                session.step()
            }
            .disabled(inputs == nil || session.status == .running)
            Button("Cancel") { session.cancel() }
                .disabled(session.status != .running)
            Spacer()
            Menu("Random Lists") {
                ForEach(MergeSession.randomListLengths, id: \.self) { count in
                    Button("\(count) values each") {
                        left = .random(count: count)
                        right = .random(count: count)
                    }
                }
            }
            .fixedSize()
        }
    }

    @ViewBuilder private var result: some View {
        switch session.status {
        case nil:
            Text("Run merges the lists in one call. Step takes one step of the same machine.")
                .foregroundStyle(.secondary)
        case .ready?, .stepping?:
            Text("Next step: \(session.location?.rawValue ?? "none")")
        case .running?:
            ProgressView("Merging…")
        case .finished(let steps)?:
            Text("Finished in \(steps) steps.")
        case .stopped(let reason)?:
            Text(reason).foregroundStyle(.red)
        }
        if let machine = session.machine, session.status != .running {
            Text(describe(machine.state)).textSelection(.enabled)
        }
    }

    private func load(_ inputs: [[Int]]) {
        session.load(left: inputs[0], right: inputs[1])
        loaded = inputs
    }
}

private struct InputRow: View {
    let title: String
    @Binding var input: MergeInput

    var body: some View {
        HStack {
            Text(title).frame(width: 44, alignment: .leading)
            if let generated = input.generated {
                Text(summary(of: generated)).lineLimit(1)
                Spacer()
                Button("Edit") { input = MergeInput(text: "") }
            } else {
                TextField("Sorted integers", text: $input.text)
            }
        }
    }
}

private struct StepList: View {
    let steps: [MergeSession.Step]

    var body: some View {
        List(steps) { step in
            VStack(alignment: .leading) {
                Text("\(step.id). \(step.action.rawValue) → at \(step.next?.rawValue ?? "none")")
                Text(describe(step.state)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
