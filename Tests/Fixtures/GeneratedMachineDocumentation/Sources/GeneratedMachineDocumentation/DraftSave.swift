import SwiftTLA
import SwiftTLAMacros

@TLAEffects
public enum DraftSaveRequest: Hashable, Sendable {
    case write(request: Int, revision: Int)
}

/// A bounded editor with at most two pending writes.
@TLAModel
public enum DraftSave {
    public struct Configuration {
        @TLADomain(Set<Bool>([false, true]))
        public let acknowledgeEveryEdit: Bool

        public init(acknowledgeEveryEdit: Bool) {
            self.acknowledgeEveryEdit = acknowledgeEveryEdit
        }
    }

    public struct State {
        public var revision: Int = 0
        public var savedRevision: Int = 0
        public var looksSaved: Bool = true
        public var nextRequest: Int = 1
        public var firstRequest: Int = 0
        public var firstRevision: Int = 0
        public var secondRequest: Int = 0
        public var secondRevision: Int = 0
    }

    public enum Action: Hashable, Codable, Sendable {
        case edit
        case save
        case acknowledged(request: Int)
        case retire(request: Int)
    }

    public static let spec: TLASpec = #spec(
        State.self, actions: Action.self, configuration: Configuration.self, effects: DraftSaveRequest.self
    ) { state, config, effects in
        Do(Action.edit, when: state.revision < 2) {
            state.revision += 1
            state.looksSaved.set(false)
        }
        Do(Action.save, when: state.savedRevision < state.revision && state.nextRequest <= 4
            && (state.firstRequest == 0 || state.secondRequest == 0)) {
            If(state.firstRequest == 0) {
                state.firstRequest.set(state.nextRequest)
                state.firstRevision.set(state.revision)
            } else: {
                state.secondRequest.set(state.nextRequest)
                state.secondRevision.set(state.revision)
            }
            effects.write(request: state.nextRequest, revision: state.revision)
            state.nextRequest += 1
        }
        Do(Action.Label.acknowledged, over: IntRange(1, through: 4)) { request in
            Guard(state.firstRequest == request || state.secondRequest == request)
            If(state.firstRequest == request) {
                If(state.firstRevision > state.savedRevision) {
                    state.savedRevision.set(state.firstRevision)
                }
                state.firstRequest.set(0)
                state.firstRevision.set(0)
            } else: {
                If(state.secondRevision > state.savedRevision) {
                    state.savedRevision.set(state.secondRevision)
                }
                state.secondRequest.set(0)
                state.secondRevision.set(0)
            }
            // The defect treats one acknowledgment as proof that every edit was saved.
            state.looksSaved.set(config.acknowledgeEveryEdit || state.savedRevision == state.revision)
        }
        Do(Action.Label.retire, over: IntRange(1, through: 4)) { request in
            Guard(state.firstRequest == request || state.secondRequest == request)
            If(state.firstRequest == request) {
                state.firstRequest.set(0)
                state.firstRevision.set(0)
            } else: {
                state.secondRequest.set(0)
                state.secondRevision.set(0)
            }
        }
        Invariant("truthfulBadge") { !state.looksSaved || state.savedRevision == state.revision }
    }
}
