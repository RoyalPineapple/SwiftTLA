import SwiftTLA
import SwiftTLAMacros

@TLAModel
public enum PreferredLevelStart {
    public struct State {
        @TLAName("Level")
        public var level: Int
        public var enabled: Bool = true

        public static var initial: Self { .init(level: 1, enabled: false) }
    }

    public enum Action: String, CaseIterable, Sendable {
        case advance
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, level: .oneOf(IntRange(0, through: 2)))
            Do(Action.advance, when: state.level < 2) { state.level.set(2) }
        }
    }
}
