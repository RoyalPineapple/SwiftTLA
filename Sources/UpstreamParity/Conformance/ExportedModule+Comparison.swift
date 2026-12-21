import Foundation
import SwiftTLA
import SwiftTLAExport

extension ExportedModule {
    /// Use the same names, selected checks and transitive INSTANCE imports as the gate export.
    /// Two paths can reach the same target. TLC needs the file once and both dependency edges.
    package func comparisonBundle(
        checking names: Set<TLAName>, checkDeadlock: Bool,
        behavior: ExportedConfiguration.Behavior = .specification, symmetry: TLAName? = nil,
        view: TLAName? = nil, profile: TLAName? = nil, identity: CompilationIdentity? = nil,
        targetIntegerBitWidth: Int = Int.bitWidth
    ) throws -> TLAModuleBundle {
        guard targetIntegerBitWidth == Int.bitWidth else {
            throw TLAModuleBundleIntegrityError.incompatibleIntegerWidth(exported: Int.bitWidth, target: targetIntegerBitWidth)
        }
        var modules: [String: TLAModuleFile] = [:]
        var edges: [TLAModuleBundle.ModuleDependency] = []
        func visit(_ current: ExportedModule, path: [String]) throws {
            for (instance, target) in current.imports.sorted(by: { $0.key.text < $1.key.text }) {
                let name = target.identifiers.module.text
                let owner = path + [instance.text]
                edges.append(.init(importingModule: current.identifiers.module.text,
                    importedModule: name, structuralPath: owner))
                if let existing = modules[name] {
                    guard existing.tla == target.tla else { throw TLAModuleBundleIntegrityError.duplicateModule(name) }
                } else {
                    modules[name] = .init(name: name, tla: target.tla)
                }
                // A shared module can appear under two owners with different substitutions.
                try visit(target, path: owner)
            }
        }
        let configuration = try checks.selecting(names, checkDeadlock: checkDeadlock, behavior: behavior,
            symmetry: symmetry, view: view, profile: profile, search: .firstViolation)
        try visit(self, path: [])
        let root = identifiers.module.text
        let files = modules.values.sorted { $0.name < $1.name }
        let provenance: TLAModuleBundle.Provenance
        if let identity {
            let ownership = [TLAModuleBundle.OwnershipEntry(moduleName: root, owningRoot: root, structuralPath: [])]
                + edges.map { .init(moduleName: $0.importedModule, owningRoot: root, structuralPath: $0.structuralPath) }
            // The native machine owns the selection. A linked bundle also depends on
            // the mappings written into the root and every transitive target module.
            var linked = identity
            if !files.isEmpty {
                let targets = files.map { $0.name + ":" + SHA256.hex(Data($0.tla.utf8)) }
                let inputs = [identity.value, root + ":" + SHA256.hex(Data(tla.utf8))] + targets
                linked = CompilationIdentity(value: SHA256.hex(Data(inputs.joined(separator: "\n").utf8)))
            }
            provenance = .compiled(identity: linked, ownership: ownership, dependencies: edges)
        } else {
            provenance = .external(dependencies: edges)
        }
        let bundle = TLAModuleBundle(root: .init(name: root, tla: tla, cfg: configuration),
            imports: files, provenance: provenance)
        try bundle.validateDeclaredClosure()
        return bundle
    }
}

extension TLAModuleBundle {
    /// Probes extend the same checked root and retain its complete set of INSTANCE dependencies.
    func withProbe(_ probe: TLAModuleFile) throws -> TLAModuleBundle {
        let edge = ModuleDependency(importingModule: probe.name, importedModule: root.name, structuralPath: [])
        let origin: Provenance
        switch provenance {
        case .compiled(let identity, let owners, let dependencies):
            let owner = OwnershipEntry(moduleName: probe.name, owningRoot: probe.name, structuralPath: [])
            origin = .compiled(identity: identity, ownership: owners + [owner], dependencies: dependencies + [edge])
        case .external(let dependencies):
            origin = .external(dependencies: dependencies + [edge])
        }
        let bundle = TLAModuleBundle(root: probe, imports: [.init(name: root.name, tla: root.tla)] + imports, provenance: origin)
        try bundle.validateDeclaredClosure()
        return bundle
    }
}
