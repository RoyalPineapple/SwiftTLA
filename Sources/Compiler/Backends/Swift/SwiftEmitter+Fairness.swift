import SwiftTLACheckedModel

/// One fairness promise the machine keeps (`MachineFairnessCondition`), read from the checked model.
struct FairnessPromise {
    /// The steps the promise is about.
    enum Steps {
        /// Every step of the model.
        case next
        /// Any of these checked actions, with any arguments.
        case any([Int])
        /// Each call of this checked action: one promise for every choice of its arguments.
        case eachCall(Int)
        /// These checked actions, one promise for each participant, their shared first argument.
        case eachParticipant([Int])

        /// The one action a projected promise can be about; `nil` for Next.
        var action: Int? {
            if case .any(let actions) = self, actions.count == 1 { return actions[0] }
            if case .eachCall(let action) = self { return action }
            return nil
        }
    }

    /// Which of the author's `on:` and `preserving:` values a projected promise reads.
    struct Projection {
        let on: Bool
        let preserving: Bool
    }

    let steps: Steps
    let strong: Bool
    var projection: Projection?
    /// The rule's parameter, when the rule is one promise for each of its values: its `on:` and `preserving:` values read
    /// that value, and the steps are the same for every value.
    var participant: Model.Parameter?
    /// A step that answers a service request: every taken alternative consumes the reply, so it always moves.
    var consumesReply = false
}

extension MacroCompilation {
    /// The model promises fairness for its own steps: on Next, on one of its own actions, or by a `@Fairness` rule
    /// that is not a profile. A held member's promises are its own.
    var promisesFairness: Bool {
        checked.nextFairness != .none
            || api.actions.contains { $0.checkedIndex.map { checked.actions[$0].fairness != .none } ?? false }
            || checked.fairnessGroups.contains { $0.target != .excluding }
    }
}

extension SwiftTLACheckedModel.Model {
    /// The `@Fairness` profiles, each a specification that leaves out the promises of the actions it names.
    var fairnessProfiles: [FairnessGroup] {
        fairnessGroups.filter { $0.target == .excluding }
    }
}
