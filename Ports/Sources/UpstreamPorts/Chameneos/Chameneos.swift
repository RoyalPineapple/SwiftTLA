// Creatures meet in pairs, change color, and count their meetings.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Chameneos/Chameneos.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Chameneos/Chameneos.tla
@TLAModel
package enum ChameneosModel {
    package enum Hue: String, CaseIterable, FiniteTLAValueDomain {
        case blue, red, yellow
        package static var defaultValue: Self { .blue }
        package static let finiteValues = allCases
    }

    package enum FadedToken: String, CaseIterable, FiniteTLAValueDomain {
        case faded = "Faded"
        package static var defaultValue: Self { .faded }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum EmptyMeetingPlace: String, CaseIterable, FiniteTLAValueDomain {
        case empty = "MeetingPlaceEmpty"
        package static var defaultValue: Self { .empty }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package typealias Color = OneOf<Hue, FadedToken>
    package typealias CreatureState = Pair<Color, Int>
    package typealias WaitingPlace = OneOf<Int, EmptyMeetingPlace>
    package enum Step: String, CaseIterable { case next = "Next" }

    package static var spec: TLASpec {
        #spec("Chameneos") { scope in
            Import(FunctionsModule.module)
            let N = scope.parameter(as: Int.self, in: Int.all)
            let M = scope.parameter(as: Int.self, in: Int.all)
            let Faded = scope.parameter(as: FadedToken.self, in: Set<FadedToken>([.faded]))
            let MeetingPlaceEmpty = scope.parameter(as: EmptyMeetingPlace.self,
                in: Set<EmptyMeetingPlace>([.empty]))
            Assume(N > 0 && M > 0)
            let creatureIDs = IntRange(1, through: M)
            let initialColors = SetExpr<Hue>.literal(.blue, .red, .yellow)
            let initialStates = SetExpr<CreatureState>.literal(
                Pair.literal(Color.first(Hue.blue), 0),
                Pair.literal(Color.first(Hue.red), 0),
                Pair.literal(Color.first(Hue.yellow), 0)
            )
            let chameneoses: SharedVariable<[Int: CreatureState]> = scope.sharedVar(initiallyIn: Functions(from: creatureIDs, to: initialStates))
            let fadedColor = Color.second(Faded)
            let empty = WaitingPlace.second(MeetingPlaceEmpty)
            let meetingPlace: SharedVariable<WaitingPlace> = scope.sharedVar(initial: empty)
            let numMeetings = scope.sharedVar(initial: 0)

            Do(Step.next) {
                With(creatureIDs) { cid in
                    Guard(chameneoses[cid].first() != fadedColor)
                    // The first creature leaves its ID here. A later Next must choose a different creature to complete the meeting.
                    If(meetingPlace == empty) {
                        If(numMeetings < N) {
                            meetingPlace.set(WaitingPlace.first(cid))
                        } else: {
                            chameneoses[cid].set(Pair.literal(
                                fadedColor, chameneoses[cid].second()))
                        }
                    } else: {
                        Guard(meetingPlace != WaitingPlace.first(cid))
                        Let(meetingPlace.assuming(Int.self)) { waiting in
                            let myColor = chameneoses[cid].first().assuming(Hue.self)
                            let otherColor = chameneoses[waiting].first().assuming(Hue.self)
                            Let(If(myColor == otherColor, then: myColor, else:
                                Select(from: initialColors) { color in
                                    color.expr != myColor && color.expr != otherColor
                                })) { newColor in
                                meetingPlace.set(empty)
                                chameneoses[cid].set(Pair.literal(
                                    Color.first(newColor.expr), chameneoses[cid].second() + 1))
                                chameneoses[waiting].set(Pair.literal(
                                    Color.first(newColor.expr), chameneoses[waiting].second() + 1))
                                numMeetings += 1
                            }
                        }
                    }
                }
            }
            Invariant("TypeOK") {
                chameneoses.keys == creatureIDs
                    && creatureIDs.allSatisfy { id in
                        let color = chameneoses[id.expr].first()
                        return (color == Color.first(Hue.blue)
                            || color == Color.first(Hue.red)
                            || color == Color.first(Hue.yellow)
                            || color == fadedColor)
                            && IntRange(0, through: N).contains(chameneoses[id.expr].second())
                    }
                    && (meetingPlace == empty || creatureIDs.contains { id in
                        meetingPlace == WaitingPlace.first(id.expr)
                    })
            }

            // Each meeting increments two personal counts and one shared count. At the limit their totals must be 2N and N.
            Invariant("SumMet") {
                let meetings = SequenceMapping(length: M) { index in
                    chameneoses[index.expr].second()
                }
                let total = Fold(meetings, startingWith: 0) { count, accumulated in
                    count + accumulated
                }
                numMeetings != N || total == 2 * N
            }
        }
    }
}

package enum ChameneosChecks {
    package typealias Run = ChameneosModel.Machine.ValidationScenario

    package static var chameneos: Run {
        get throws {
            try .run("Chameneos",
                     configuration: .init(N: 4, M: 4, Faded: .faded, MeetingPlaceEmpty: .empty),
                     checking: [.TypeOK, .SumMet],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [chameneos] } }
}
