import SortAlgorithms
import SwiftUI

@main
struct SortVisualizerApp: App {
    var body: some Scene {
        WindowGroup("Sort Visualizer") { SortWindow() }
    }
}

/// Plays one run for the window.
///
/// The run owns the machine generated from the selected model. The session keeps only what the
/// window needs: the input, the last frame, and the playback task.
@MainActor
final class SortSession: ObservableObject {
    @Published var algorithm = SortAlgorithm.bubble { didSet { reset() } }
    @Published var count = 32.0 { didSet { shuffle() } }
    @Published var stepsPerSecond = 20.0
    @Published private(set) var frame = SortFrame(items: [])
    /// The steps the generated machine has taken. One move in the window takes one to three.
    @Published private(set) var steps = 0
    @Published private(set) var playing = false
    /// The message of a step that threw. The run stops there.
    @Published private(set) var failure: String?

    private var input: [Int] = []
    private var sort: (any SortRun)?
    private var playback: Task<Void, Never>?

    init() { shuffle() }

    var canStep: Bool { !frame.finished && failure == nil }

    func shuffle() {
        input = Array(1...Int(count)).shuffled()
        reset()
    }

    func reset() {
        pause()
        frame = SortFrame(items: input, note: "Ready")
        steps = 0
        failure = nil
        do {
            sort = try algorithm.run(input)
        } catch {
            sort = nil
            failure = String(describing: error)
        }
    }

    /// Takes one move: the run sends the machine its next action or actions.
    func step() {
        advance { try $0.step() }
    }

    /// Runs the machine to its end with `runToCompletion`.
    func runToEnd() {
        pause()
        advance { try $0.runToEnd() }
    }

    private func advance(_ move: (inout any SortRun) throws -> SortFrame) {
        guard canStep, var current = sort else { return }
        do {
            frame = try move(&current)
        } catch {
            failure = String(describing: error)
            pause()
        }
        steps = current.machineSteps
        sort = current
    }

    func play() {
        guard !playing, canStep else { return }
        playing = true
        playback = Task { [weak self] in
            while let self, !Task.isCancelled, self.canStep {
                self.step()
                try? await Task.sleep(for: .seconds(1 / self.stepsPerSecond))
            }
            self?.playing = false
        }
    }

    func pause() {
        playback?.cancel()
        playback = nil
        playing = false
    }
}

private struct SortWindow: View {
    @StateObject private var run = SortSession()

    var body: some View {
        VStack(spacing: 14) {
            Picker("Algorithm", selection: $run.algorithm) {
                ForEach(SortAlgorithm.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Bars(frame: run.frame, values: run.frame.items, isOutput: false)
                .frame(minHeight: 220)
            if run.algorithm == .merge {
                Bars(frame: run.frame, values: run.frame.output, isOutput: true)
                    .frame(height: 110)
                    .overlay(alignment: .topLeading) {
                        Text("Merged so far").font(.caption).foregroundStyle(.secondary)
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(run.failure ?? run.frame.note).font(.headline)
                        .foregroundStyle(run.failure == nil ? Color.primary : Color.red)
                    Spacer()
                    Text("\(run.steps) machine steps").monospacedDigit().foregroundStyle(.secondary)
                }
                Text(run.algorithm.statedProperties).font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button(run.playing ? "Pause" : "Play", systemImage: run.playing ? "pause.fill" : "play.fill") {
                    run.playing ? run.pause() : run.play()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!run.canStep)
                Button("Step", systemImage: "forward.frame.fill") { run.pause(); run.step() }
                    .disabled(!run.canStep)
                Button("Run to End", systemImage: "forward.end.fill") { run.runToEnd() }
                    .disabled(!run.canStep)
                Button("Reset", systemImage: "arrow.counterclockwise") { run.reset() }
                Button("Shuffle", systemImage: "shuffle") { run.shuffle() }
                Divider().frame(height: 20)
                Text("Speed")
                Slider(value: $run.stepsPerSecond, in: 2...200).frame(width: 140)
                Text("Bars")
                Slider(value: $run.count, in: 8...96, step: 1).frame(width: 140)
                Text("\(Int(run.count))").monospacedDigit().frame(width: 28, alignment: .trailing)
            }
        }
        .padding(20)
        .frame(minWidth: 900, minHeight: 480)
    }
}

/// One bar for each value. Colour says what the last step did to it.
private struct Bars: View {
    let frame: SortFrame
    let values: [Int]
    let isOutput: Bool

    var body: some View {
        GeometryReader { area in
            let slots = max(frame.items.count, 1)
            let tallest = CGFloat(max(frame.items.max() ?? 1, 1))
            let spacing: CGFloat = slots > 64 ? 1 : 2
            let width = max((area.size.width - spacing * CGFloat(slots - 1)) / CGFloat(slots), 1)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: min(width / 3, 3))
                        .fill(colour(at: index))
                        .frame(width: width, height: max(area.size.height * CGFloat(value) / tallest, 2))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .animation(.easeOut(duration: 0.08), value: values)
        }
    }

    private func colour(at index: Int) -> Color {
        if isOutput { return .green }
        if frame.written.contains(index) { return .orange }
        if frame.compared.contains(index) { return .yellow }
        if frame.settled.contains(index) { return .green }
        if frame.runs.first?.contains(index) == true { return .blue }
        if frame.runs.last?.contains(index) == true, frame.runs.count == 2 { return .purple }
        return .gray.opacity(0.55)
    }
}
