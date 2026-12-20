/// The member reader resolves paths to field IDs and binds the output parameter once.
/// These statements run through the same sequencer as the rest of the action.
package enum OutputRoute {
    case standalone(FieldID)
    case owned(Handler)
    case linked(Queue)

    package struct Handler {
        package let parameter: LocalID
        package let body: [Stmt]

        package init(parameter: LocalID, body: [Stmt]) {
            self.parameter = parameter
            self.body = body
        }
    }

    package struct Queue {
        let field: FieldID
        let capacity: Int
        let element: ModelType

        package init(field: FieldID, capacity: Int, family: ModelType.Enumeration) throws(Expr.Malformed) {
            guard capacity > 0 else { throw Expr.Malformed(description: "A linked queue needs positive capacity") }
            self.field = field
            self.capacity = capacity
            element = .enumeration(family)
        }

        package func deliver(to handler: Handler, at span: SourceSpan) throws(Expr.Malformed) -> [Stmt] {
            let queue = Expr.field(field, .array(element), at: span)
            let zero = Expr.int(0, at: span)
            let count = try Expr.apply(.arrayCount, [queue], at: span)
            return [
                .when(try .apply(.intGreater, [count, zero], at: span), span),
                .local(handler.parameter, try .apply(.arraySubscript, [queue, zero], at: span), span),
                .assign(field, try .apply(.arrayRemovingFirst, [queue], at: span), span)
            ] + handler.body
        }
    }

    package func emit(_ value: Expr, at span: SourceSpan) throws(Expr.Malformed) -> [Stmt] {
        switch self {
        case .owned(let handler):
            return [.local(handler.parameter, value, span)] + handler.body
        case .standalone(let field):
            let list = Expr.field(field, .array(value.type), at: span)
            return [.assign(field, try .apply(.arrayAppending, [list, value], at: span), span)]
        case .linked(let queue):
            let list = Expr.field(queue.field, .array(queue.element), at: span)
            let count = try Expr.apply(.arrayCount, [list], at: span)
            let room = try Expr.apply(.intLess, [count, .int(queue.capacity, at: span)], at: span)
            return [.when(room, span), .assign(queue.field, try .apply(.arrayAppending, [list, value], at: span), span)]
        }
    }
}
