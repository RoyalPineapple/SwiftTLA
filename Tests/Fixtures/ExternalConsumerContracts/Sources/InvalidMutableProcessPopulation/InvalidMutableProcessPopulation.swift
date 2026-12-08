import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum InvalidMutableProcessPopulationModel {
    struct State { var activeDevices: Set<String> = ["east", "west"] }
    enum Action: Hashable, Sendable { case advance(process: String), Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InvalidMutableProcessPopulation") { state in
            let algorithm = Algorithm {
                Each(state.activeDevices) { _ in
                    Do(Action.Label.advance) { Skip() }
                }
            }
            algorithm
        }
    }
}
