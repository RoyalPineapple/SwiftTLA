import SwiftUI

struct ClockView: View {
    @State private var machine: ClockModel.Machine?
    @State private var diagnostic = ""

    var body: some View {
        VStack {
            if let state = machine?.state {
                Text("Time: \(state.hour):\(state.minute):\(state.second)")
                Button("Tick") {
                    do {
                        guard var machine else { return }
                        try machine.send(.tick)
                        self.machine = machine
                        diagnostic = ""
                    } catch {
                        diagnostic = String(describing: error)
                    }
                }
            } else {
                ProgressView()
            }

            if diagnostic.isEmpty == false {
                Text(diagnostic)
            }
        }
        .task {
            guard machine == nil else { return }
            do {
                machine = try ClockModel.Machine.makeMachine(
                    .init(hour: 16, minute: 19, second: 59)
                )
            } catch {
                diagnostic = String(describing: error)
            }
        }
    }
}
