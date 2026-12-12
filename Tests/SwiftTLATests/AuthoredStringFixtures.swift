import SwiftTLA
import SwiftTLAMacros

// Generated authored string equality must still use Swift's canonical identity.
private func == (lhs: String, rhs: String) -> Bool { lhs.utf8.elementsEqual(rhs.utf8) }

@TLAModel
enum AuthoredStringModel {
    typealias Text = Swift.String

    enum Raw: String, CaseIterable, FiniteTLAValueDomain {
        case decomposed = "e\u{301}"
        static var defaultValue: Self { .decomposed }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct Configuration {
        @TLADomain(Set<String>(["é"])) let needle: Text
    }

    struct State {
        var label: Text
        var raw: FormalString
        var advanced: Bool = false
    }

    enum Action: String, CaseIterable, Sendable { case advance, importRaw }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) {
            (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope, label: .value("é"), raw: .value(Expr(Raw.decomposed).assuming(FormalString.self)))
            Do(Action.advance) {
                Guard(state.label == config.needle && state.label == "é" && state.raw != "é")
                Assign(state.advanced, to: true)
            }
            Do(Action.importRaw) {
                Assign(state.label, to: state.raw.assuming(Text.self))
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
        equalThroughConformance(lhs.label, rhs.label) && lhs.raw == rhs.raw && lhs.advanced == rhs.advanced
    }
}
