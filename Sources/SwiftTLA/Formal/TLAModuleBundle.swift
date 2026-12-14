import Foundation

/// The header comment that marks a module written with SwiftTLA's configured 64-bit integers.
package enum ConfiguredInt64Header {
  package static let declaration = "\\* SwiftTLA configured integers: int64-v1"

  package static func isDeclared(in source: String) -> Bool {
    source.split(separator: "\n").dropFirst().prefix(while: { $0.hasPrefix("\\*") })
      .contains(Substring(declaration))
  }
}

/// One source file in a TLA+ module bundle.
///
/// The root file may own a TLC configuration. Imported files are source
/// dependencies while root configuration remains separate.
public struct TLAModuleFile: Sendable, Equatable {
  public let name: String
  public let tla: String
  public let cfg: String?

  package init(name: String, tla: String, cfg: String? = nil) {
    self.name = name
    self.tla = tla
    self.cfg = cfg
  }
}

/// A post-render integrity failure in a TLA+ module bundle.
///
/// Reports a mismatch between emitted files and the linked module closure
/// staged for TLC.
package enum TLAModuleBundleIntegrityError: Error, Equatable, Sendable, CustomStringConvertible {
  case duplicateModule(String)
  case missingModule(module: String, importedBy: String, line: Int)
  case undeclaredModule(module: String, root: String)
  case unreachableModule(module: String, root: String)
  case cyclicModule(module: String, path: [String])

  package var description: String {
    switch self {
    case .duplicateModule(let name):
      return "The module bundle contains more than one \(name).tla source file."
    case .missingModule(let module, let importedBy, let line):
      return "\(importedBy).tla line \(line) requires \(module).tla, but the bundle does not contain it."
    case .undeclaredModule(let module, let root):
      return "The bundle rooted at \(root).tla contains undeclared module \(module).tla."
    case .unreachableModule(let module, let root):
      return "The declared module \(module).tla is not reachable from \(root).tla."
    case .cyclicModule(let module, let path):
      return "The module bundle has a cycle through \(module): \(path.joined(separator: " -> "))."
    }
  }
}

/// The complete source input required to run TLC for one SwiftTLA model.
public struct TLAModuleBundle: Sendable, Equatable {
  /// One linked module's provenance in a module bundle.
  package struct OwnershipEntry: Sendable, Equatable, Codable {
    package let moduleName: String
    package let owningRoot: String
    package let structuralPath: [String]

    package init(moduleName: String, owningRoot: String, structuralPath: [String]) {
      self.moduleName = moduleName
      self.owningRoot = owningRoot
      self.structuralPath = structuralPath
    }
  }

  /// One source-level module relationship retained by compilation.
  package struct ModuleDependency: Sendable, Equatable, Codable {
    package let importingModule: String
    package let importedModule: String
    package let structuralPath: [String]

    package init(
      importingModule: String,
      importedModule: String,
      structuralPath: [String]
    ) {
      self.importingModule = importingModule
      self.importedModule = importedModule
      self.structuralPath = structuralPath
    }
  }

  /// Provenance identifies compiler-linked output and external formal-source input.
  package enum Provenance: Sendable, Equatable {
    case compiled(
      identity: CompilationIdentity,
      ownership: [OwnershipEntry],
      dependencies: [ModuleDependency]
    )
    case external(dependencies: [ModuleDependency])
  }

  public let root: TLAModuleFile
  public let imports: [TLAModuleFile]
  package let provenance: Provenance

  package init(
    root: TLAModuleFile,
    imports: [TLAModuleFile] = [],
    provenance: Provenance
  ) {
    self.root = root
    self.imports = imports
    self.provenance = provenance
  }

  /// Creates a bundle supplied by an external formal-source boundary.
  /// The imports contain the complete nonstandard module closure.
  package static func external(
    root: TLAModuleFile,
    imports: [TLAModuleFile] = [],
    dependencies: [ModuleDependency] = []
  ) -> Self {
    return Self(
      root: root,
      imports: imports,
      provenance: .external(dependencies: dependencies)
    )
  }

  public var tla: String { root.tla }
  public var cfg: String { root.cfg ?? "" }
  public var files: [TLAModuleFile] { imports + [root] }

  package var usesConfiguredInt64: Bool {
    guard case .compiled = provenance else { return false }
    return ConfiguredInt64Header.isDeclared(in: root.tla)
  }

  package var usesFormalStringEncoding: Bool {
    if usesConfiguredInt64 { return true }
    let declaredInModule = files.contains { file in
      file.tla.split(separator: "\n", maxSplits: 2).dropFirst().first
        == Substring(FormalStringEncoding.declaration)
    }
    if declaredInModule { return true }
    guard case .compiled = provenance else { return false }
    return root.cfg?.contains("\"" + FormalStringEncoding.prefix) == true
  }

  /// Preserve the module and its declared closure while selecting a different
  /// configuration for a formal-tool invocation.
  public func replacingConfiguration(_ configuration: String) -> Self {
    Self(root: .init(name: root.name, tla: root.tla, cfg: configuration),
      imports: imports, provenance: provenance)
  }

  /// Checks that the bundle materializes its declared module closure.
  package func validateDeclaredClosure() throws {
    var sources: [String: TLAModuleFile] = [:]
    for file in files {
      guard sources[file.name] == nil else {
        throw TLAModuleBundleIntegrityError.duplicateModule(file.name)
      }
      sources[file.name] = file
    }

    let dependencies: [ModuleDependency]
    let expectedModules: Set<String>
    let ownsRoot: Bool
    switch provenance {
    case .compiled(_, let compiledOwnership, let compiledDependencies):
      dependencies = compiledDependencies
      expectedModules = Set(compiledOwnership.map(\.moduleName))
      ownsRoot = compiledOwnership.contains(where: {
        $0.moduleName == root.name && $0.owningRoot == root.name
      })
    case .external(let declaredDependencies):
      dependencies = declaredDependencies
      expectedModules = Set(sources.keys)
      ownsRoot = true
    }
    guard ownsRoot else {
      throw TLAModuleBundleIntegrityError.missingModule(
        module: root.name,
        importedBy: root.name,
        line: 0
      )
    }
    let missingModules = expectedModules.subtracting(sources.keys)
    if let missing = missingModules.min() {
      let importingModule = dependencies.first(where: {
        $0.importedModule == missing
      })?.importingModule ?? root.name
      throw TLAModuleBundleIntegrityError.missingModule(
        module: missing,
        importedBy: importingModule,
        line: 0
      )
    }
    if let unexpected = Set(sources.keys).subtracting(expectedModules).min() {
      throw TLAModuleBundleIntegrityError.undeclaredModule(
        module: unexpected,
        root: root.name
      )
    }

    for dependency in dependencies {
      guard sources.keys.contains(dependency.importingModule) else {
        throw TLAModuleBundleIntegrityError.missingModule(
          module: dependency.importingModule,
          importedBy: root.name,
          line: 0
        )
      }
      guard sources.keys.contains(dependency.importedModule) else {
        throw TLAModuleBundleIntegrityError.missingModule(
          module: dependency.importedModule,
          importedBy: dependency.importingModule,
          line: 0
        )
      }
    }

    // The modules numbered by name; the search reads each module's dependencies in list order.
    let names = sources.keys.sorted()
    let numbers = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0 + 1) })
    var successors = [[Int]](repeating: [], count: names.count)
    for dependency in dependencies {
      guard let from = numbers[dependency.importingModule], let to = numbers[dependency.importedModule] else { continue }
      successors[from - 1].append(to)
    }
    guard let rootNumber = numbers[root.name] else {
      throw TLAModuleBundleIntegrityError.missingModule(module: root.name, importedBy: root.name, line: 0)
    }
    let search = try PostOrderClosure.run(.init(successors: successors, roots: [rootNumber]))
    if let module = search.cycle.last {
      throw TLAModuleBundleIntegrityError.cyclicModule(
        module: names[module - 1],
        path: search.cycle.map { names[$0 - 1] }
      )
    }
    if let unreachable = names.indices.first(where: { search.discovered[$0] == 0 }) {
      throw TLAModuleBundleIntegrityError.unreachableModule(
        module: names[unreachable],
        root: root.name
      )
    }
  }
}
