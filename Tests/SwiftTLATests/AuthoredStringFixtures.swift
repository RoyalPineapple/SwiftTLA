import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum AuthoredStringModel {
    typealias Text = Swift.String

    struct Configuration {
        @TLADomain(Set<String>(["é"])) let needle: Text
    }

    struct State {
        var label: Text
        var advanced: Bool = false
    }

    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) {
            (scope: SpecificationScope, config: Configuration.Fields) in
            // The initial label is the decomposed spelling; the guard compares it with the composed one.
            let state = State.initially(in: scope, label: .value("e\u{301}"))
            Do(Action.advance) {
                Guard(state.label == config.needle && state.label == "é" && !state.advanced)
                Assign(state.advanced, to: true)
            }
        }
    }
}

// Use the Equatable witness so the file-local overload still challenges generated expressions
// without interfering with the compiler's synthesized comparisons for these two structs.
private func equalThroughConformance<T: Equatable>(_ lhs: T, _ rhs: T) -> Bool { lhs == rhs }

extension AuthoredStringModel.Configuration: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        equalThroughConformance(lhs.needle, rhs.needle)
    }
}

extension AuthoredStringModel.State: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        equalThroughConformance(lhs.label, rhs.label) && lhs.advanced == rhs.advanced
    }
}
