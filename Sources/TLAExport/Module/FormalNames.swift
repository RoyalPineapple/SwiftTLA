import SwiftTLACheckedModel

/// The TLA+ identifier the export gives each declaration of a checked model, in the model's own order.
///
/// `Names` decides every identifier of the module; this exposes the ones the Swift machine writes too: its state
/// projection tokens, configuration tokens, action calls and claim names. The machine is compared with TLC on the
/// exported module, so it takes these names from here and never chooses its own.
package struct FormalNames: Sendable {
    /// Each of `Model.fields`.
    package let fields: [TLAName]
    /// Each of `Model.settings`.
    package let settings: [TLAName]
    /// Each of `Model.actions`.
    package let actions: [TLAName]
    /// The parameters of each of `Model.actions`, as the action's operator binds them.
    package let parameters: [[TLAName]]
    /// Each of `Model.claims`, `Model.temporals` and `Model.refinements`.
    package let claims: [TLAName]
    package let temporals: [TLAName]
    package let refinements: [TLAName]
    /// Each state view (`@StateView`) of `Model.helpers`, in order: the operator the configuration's `VIEW` names.
    package let views: [TLAName]
    /// The step that keeps everything once every process has returned. Nil for a model without processes, which has none.
    package let terminating: TLAName?

    package init(_ model: Model) throws(ExportDefect) {
        let names = try Names(model)
        fields = names.fields
        settings = names.settings
        actions = names.actions
        parameters = names.parameters
        claims = names.claims
        temporals = names.temporals
        refinements = names.refinements
        views = model.helpers.indices.filter { model.helpers[$0].isStateView }.map { names.helpers[$0] }
        terminating = model.processes.isEmpty ? nil : names.terminating
    }
}
