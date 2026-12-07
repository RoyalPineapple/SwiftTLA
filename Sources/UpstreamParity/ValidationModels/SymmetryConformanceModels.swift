import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SymmetryConformanceScope2: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    package struct State {
        package var chosen: FormalDictionary<Member, Int>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Choose") case choose(member: Member)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ModelCollection2") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                chosen: .value(Function<Member, Int>.mapping { _ in 0 }.assuming(FormalDictionary<Member, Int>.self)))
            Constant("m0", Member.m0)
            Constant("m1", Member.m1)
            let memberSymmetry = Symmetry(Set(Member.all))
            memberSymmetry

            Do(Action.Label.choose, over: Member.all) { member in
                Guard(state.chosen[member] == 0)
                Assign(state.chosen[member], to: 1)
            }
        }
    }
}

@TLAModel
package enum SymmetryConformanceScope3: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    package struct State {
        package var chosen: FormalDictionary<Member, Int>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Choose") case choose(member: Member)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ModelCollection3") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                chosen: .value(Function<Member, Int>.mapping { _ in 0 }.assuming(FormalDictionary<Member, Int>.self)))
            Constant("m0", Member.m0)
            Constant("m1", Member.m1)
            Constant("m2", Member.m2)
            let memberSymmetry = Symmetry(Set(Member.all))
            memberSymmetry

            Do(Action.Label.choose, over: Member.all) { member in
                Guard(state.chosen[member] == 0)
                Assign(state.chosen[member], to: 1)
            }
        }
    }
}

@TLAModel
package enum SymmetryConformanceScope4: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2, m3

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    package struct State {
        package var chosen: FormalDictionary<Member, Int>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Choose") case choose(member: Member)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ModelCollection4") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                chosen: .value(Function<Member, Int>.mapping { _ in 0 }.assuming(FormalDictionary<Member, Int>.self)))
            Constant("m0", Member.m0)
            Constant("m1", Member.m1)
            Constant("m2", Member.m2)
            Constant("m3", Member.m3)
            let memberSymmetry = Symmetry(Set(Member.all))
            memberSymmetry

            Do(Action.Label.choose, over: Member.all) { member in
                Guard(state.chosen[member] == 0)
                Assign(state.chosen[member], to: 1)
            }
        }
    }
}

@TLAModel
package enum SymmetryConformanceScope5: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2, m3, m4

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    package struct State {
        package var chosen: FormalDictionary<Member, Int>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Choose") case choose(member: Member)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ModelCollection5") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                chosen: .value(Function<Member, Int>.mapping { _ in 0 }.assuming(FormalDictionary<Member, Int>.self)))
            Constant("m0", Member.m0)
            Constant("m1", Member.m1)
            Constant("m2", Member.m2)
            Constant("m3", Member.m3)
            Constant("m4", Member.m4)
            let memberSymmetry = Symmetry(Set(Member.all))
            memberSymmetry

            Do(Action.Label.choose, over: Member.all) { member in
                Guard(state.chosen[member] == 0)
                Assign(state.chosen[member], to: 1)
            }
        }
    }
}
