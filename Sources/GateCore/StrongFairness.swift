import SwiftTLACheckedModel

/// Strong fairness the running actors can keep.
///
/// Each linked model runs on an actor of its own. A step that must wait for room in another model's mailbox can lose
/// that room to another sender each time it frees, so the runtime keeps only weak fairness for it. The check must not
/// promise more than the app does, so the gate refuses `@Fair(.strong)` wherever it reaches such a step: on the
/// action, on its process, on the model, or in a `.strong` fairness rule. A step that sends only its own outputs to
/// its holder, or sends nothing, keeps strong fairness: only its own model fills that mailbox.
enum StrongFairness {
    /// For each action that can send to another model's mailbox, that mailbox, as the model's code names it: a
    /// `$member.send`, an awaited call's request, or any message `Stmt.mostMessages(in:)` counts on a link queue.
    static func linkSends(
        _ actions: [Model.Action], messages: [[MessageDestination: Int]],
        rooms: [(field: FieldID, path: [Int], link: String?)], calls: [LinkedCalls.Invocation]
    ) -> [Int: String] {
        var sends: [Int: String] = [:]
        func note(_ index: Int, _ link: String) {
            if let known = sends[index], known <= link { return }
            sends[index] = link
        }
        for (index, action) in actions.enumerated() {
            // Retain the conservative test for an append inside a dictionary of
            // copies, even if its actual key is unavailable to the room projection.
            for room in rooms where room.path.isEmpty {
                guard let link = room.link, appends(to: room.field, in: action.body) else { continue }
                note(index, link)
            }
            for (destination, count) in messages[index] where count > 0 {
                switch destination {
                case .requirement(let role):
                    note(index, "$" + role)
                case .queue(let field, let path):
                    if let link = rooms.first(where: { $0.field == field && $0.path == path })?.link { note(index, link) }
                case .output(let field, _):
                    if let link = rooms.first(where: { $0.field == field && $0.path.isEmpty })?.link { note(index, link) }
                }
            }
        }
        for call in calls where actions.indices.contains(call.action) { note(call.action, "$" + call.service) }
        return sends
    }

    /// Whether `body` adds a message to the queue in `field` anywhere in the value it writes there.
    private static func appends(to field: FieldID, in body: [Stmt]) -> Bool {
        func appending(_ value: Expr) -> Bool {
            if case .apply(.arrayAppending, _) = value.kind { return true }
            return value.children.contains(where: appending)
        }
        return body.contains { statement in
            switch statement {
            case .assign(let written, let value, _): written == field && appending(value)
            case .branch(_, let yes, let no, _): appends(to: field, in: yes) || appends(to: field, in: no)
            case .send, .when, .assertion, .pick, .local, .request: false
            }
        }
    }

    static func refusals(
        _ actions: [Model.Action], sends: [Int: String], authored: [Gate.ActionHeader], ownSteps: Set<Int>,
        next: Model.Fairness, at expressions: ExprReader
    ) -> [Refusal] {
        var refusals: [Refusal] = []
        for (index, link) in sends.sorted(by: { $0.key < $1.key }) {
            let action = actions[index]
            let name = action.name.unescapedSwift
            if [.strong, .strongEach].contains(action.fairness) {
                if let header = authored.first(where: { $0.name == action.name }),
                   let mark = try? Gate.fairMark(in: header.method.attributes) {
                    let fix = action.fairness == .strongEach ? "@Fair(.each)" : "@Fair"
                    refusals.append(expressions.refuse(mark.attribute, message(name, link, "Use `\(fix)`.")))
                } else if ownSteps.contains(index) {
                    refusals.append(Refusal(message: message(name, link,
                        "Remove `@Fair(.strong)` from its process: a process is weakly fair already."), span: action.span))
                } else {
                    refusals.append(Refusal(message: message(name, link, "Use `@Fair`."), span: action.span))
                }
            }
            if next == .strong {
                refusals.append(Refusal(message: message(name, link, "Use `@Fair` on the model."), span: action.span))
            }
        }
        return refusals
    }

    /// A `.strong` fairness rule that names a step that can send to another model's mailbox.
    static func refusal(_ group: Model.FairnessGroup, actions: [Model.Action], sends: [Int: String]) -> Refusal? {
        guard let index = group.actions.first(where: { sends[$0] != nil }), let link = sends[index] else { return nil }
        return Refusal(message: message(actions[index].name.unescapedSwift, link, "Use `.weak`.", mark: "`.strong`"),
            span: group.span)
    }

    private static func message(_ step: String, _ link: String, _ fix: String, mark: String = "`@Fair(.strong)`") -> String {
        "\(mark) can't be kept for `\(step)`: it waits for room in `\(link)`'s mailbox, which another sender can take "
            + "each time it frees. \(fix)"
    }
}
