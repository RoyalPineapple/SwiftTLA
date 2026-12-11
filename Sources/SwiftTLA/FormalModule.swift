import Foundation


extension ConfiguredInt64 {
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

  init(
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
    return ConfiguredInt64.isDeclared(in: root.tla)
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
    var machine = try PostOrderClosure.Machine.makeMachine(configuration: .init(successors: successors, roots: [rootNumber]))
    _ = try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
    if let module = machine.state.cycle.last {
      throw TLAModuleBundleIntegrityError.cyclicModule(
        module: names[module - 1],
        path: machine.state.cycle.map { names[$0 - 1] }
      )
    }
    if let unreachable = names.indices.first(where: { machine.state.discovered[$0] == 0 }) {
      throw TLAModuleBundleIntegrityError.unreachableModule(
        module: names[unreachable],
        root: root.name
      )
    }
  }
}

/// Imports a named TLA+ module as a source dependency.
///
/// The exporter writes the module separately and the consumer emits an
/// `EXTENDS` relationship, matching TLA+ module semantics.
public struct FormalModuleReplacement: Sendable, Equatable {
  /// The imported module operator to replace in a TLC configuration.
  public let operatorName: String
  /// The consumer-module definition that supplies the replacement value.
  public let definitionName: String
  /// The finite formal expression used by both SwiftTLA and TLC.
  public let expression: StateExpr

  public init(operatorName: String, definitionName: String, expression: StateExpr) {
    self.operatorName = operatorName
    self.definitionName = definitionName
    self.expression = expression
  }
}

/// Typed TLC configuration for one imported formal module.
///
/// The module remains a separate `.tla` source file. Its replacement values
/// live in the consumer module and are connected with scoped `.cfg` bindings.
public struct FormalModuleConfiguration: Sendable, Equatable {
  public let moduleName: String
  public let replacements: [FormalModuleReplacement]

  public init(moduleName: String, replacements: [FormalModuleReplacement]) {
    self.moduleName = moduleName
    self.replacements = replacements
  }
}

/// A validated, source-owned formal module graph for one compiled root.
///
/// Entries are dependency-first and include the root exactly once. Edges
/// preserve declared imports and named instances.
package struct FormalModuleClosure: Sendable {
  struct ModuleID: Hashable, Sendable {
    let ordinal: Int
  }

  struct ModulePlanContext: Sendable {
    let closure: FormalModuleClosure
    let incomingModuleParameters: [FormalModuleReplacement]
  }

  struct LinkedOperatorPlan: Sendable {
    let recursiveFunctions: [RecursiveFunc]
    let formalOperatorDefinitions: [FormalOperatorDefinition]
  }

  struct Entry: Sendable {
    let id: ModuleID
    let module: TLASpec
    let owningRoot: String
    let structuralPath: [String]
  }

  enum EdgeKind: Sendable, Equatable {
    case importModule(configuration: FormalModuleConfiguration?)
    case namedInstance(namespace: String, arguments: [ModuleArgument])
  }

  struct Edge: Sendable, Equatable {
    let owningRoot: String
    let fromModule: String
    let toModule: String
    let structuralPath: [String]
    let kind: EdgeKind
  }

  let root: Entry
  let entries: [Entry]
  let edges: [Edge]
  let linkedOperators: LinkedOperatorPlan

  func planContext(for entry: Entry) throws -> ModulePlanContext {
    // The modules reachable from the entry, numbered in entry order.
    let numbers = Dictionary(entries.enumerated().map { ($1.module.name, $0 + 1) }) { first, _ in first }
    var successors = [[Int]](repeating: [], count: entries.count)
    for edge in edges {
      guard let from = numbers[edge.fromModule], let to = numbers[edge.toModule] else { continue }
      successors[from - 1].append(to)
    }
    var reachable: Set<String> = [entry.module.name]
    if let start = numbers[entry.module.name] {
      var machine = try ReachableClosure.Machine.makeMachine(configuration: .init(successors: successors, seeds: [start]))
      _ = try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)
      reachable.formUnion(entries.indices.filter { machine.state.reached[$0] }.map { entries[$0].module.name })
    }
    let entries = entries.filter { reachable.contains($0.module.name) }
    let edges = edges.filter {
      reachable.contains($0.fromModule) && reachable.contains($0.toModule)
    }
    let incomingModuleParameters = self.edges.flatMap { edge -> [FormalModuleReplacement] in
      guard edge.toModule == entry.module.name,
            case .importModule(let configuration) = edge.kind else { return [] }
      return configuration?.replacements ?? []
    }
    return .init(
      closure: .init(
        root: entry,
        entries: entries,
        edges: edges,
        linkedOperators: Self.makeLinkedOperatorPlan(root: entry, entries: entries, edges: edges)
      ),
      incomingModuleParameters: incomingModuleParameters
    )
  }

  /// The recursive functions and operator definitions the root sees, its own last, each imported one
  /// with its import's replacements and each instance's qualified by its namespace.
  ///
  /// Entries are dependency-first: they are the post-order of the module closure search
  /// (`PostOrderClosure`), and a sub-closure keeps that order. So a fold in entry order meets every
  /// related module before the modules that relate to it, and keeps for each module what its
  /// relationships contribute. A module reached along two paths contributes along each.
  private static func makeLinkedOperatorPlan(
    root: Entry,
    entries: [Entry],
    edges: [Edge]
  ) -> LinkedOperatorPlan {
    let modules = Dictionary(uniqueKeysWithValues: entries.map { ($0.module.name, $0.module) })
    let edgesByModule = Dictionary(grouping: edges) { $0.fromModule }
    var importedFunctions: [String: [RecursiveFunc]] = [:]
    var importedDefinitions: [String: [FormalOperatorDefinition]] = [:]

    func recursiveFunctions(
      named name: String,
      replacements: [FormalModuleReplacement]
    ) -> [RecursiveFunc] {
      guard let module = modules[name] else { return [] }
      let values = Dictionary(uniqueKeysWithValues: replacements.map { ($0.operatorName, $0.expression) })
      return importedFunctions[name, default: []] + module.recursiveFuncs.map { $0.substitutingVariables(values) }
    }

    func formalOperatorDefinitions(
      _ name: String,
      replacements: [FormalModuleReplacement]
    ) -> [FormalOperatorDefinition] {
      guard let module = modules[name] else { return [] }
      let values = Dictionary(uniqueKeysWithValues: replacements.map { ($0.operatorName, $0.expression) })
      return importedDefinitions[name, default: []]
        + module.formalOperatorDefinitions.map { $0.substitutingVariables(values) }
    }

    for entry in entries {
      var functions: [RecursiveFunc] = []
      var definitions: [FormalOperatorDefinition] = []
      for edge in edgesByModule[entry.module.name, default: []] {
        switch edge.kind {
        case .importModule(let configuration):
          functions += recursiveFunctions(named: edge.toModule, replacements: configuration?.replacements ?? [])
          definitions += formalOperatorDefinitions(edge.toModule, replacements: configuration?.replacements ?? [])
        case .namedInstance(let namespace, let arguments):
          let values = Dictionary(uniqueKeysWithValues: arguments.map { ($0.parameter, $0.value) })
          let instanceFunctions = recursiveFunctions(named: edge.toModule, replacements: [])
          let functionNames = Set(instanceFunctions.map(\.name))
          functions += instanceFunctions.map { function in
            let scoped = function.substitutingVariables(values)
            return RecursiveFunc(
              name: "\(namespace)!\(function.name)", params: scoped.params,
              body: StateExpr.renamingRecursiveCalls(in: scoped.body) {
                functionNames.contains($0) ? "\(namespace)!\($0)" : $0
              }
            )
          }
          let instanceDefinitions = formalOperatorDefinitions(edge.toModule, replacements: [])
          let definitionNames = Set(instanceDefinitions.map(\.name))
          definitions += instanceDefinitions.map { definition in
            let scoped = definition.substitutingVariables(values)
            return FormalOperatorDefinition(
              name: "\(namespace)!\(definition.name)", parameters: scoped.parameters,
              body: StateExpr.renamingRecursiveCalls(in: scoped.body) {
                definitionNames.contains($0) ? "\(namespace)!\($0)" : $0
              }
            )
          }
        }
      }
      importedFunctions[entry.module.name] = functions
      importedDefinitions[entry.module.name] = definitions
    }

    return .init(
      recursiveFunctions: recursiveFunctions(named: root.module.name, replacements: []),
      formalOperatorDefinitions: formalOperatorDefinitions(root.module.name, replacements: [])
    )
  }

  static func resolve(root: TLASpec) throws -> FormalModuleClosure {

    func diagnostic(
      _ code: CompilationDiagnostic.Code,
      path: [String],
      expected: String,
      actual: String,
      nextSafeAction: String
    ) -> CompilationDiagnostic {
      CompilationDiagnostic(
        code: code,
        stage: .linking,
        path: path.joined(separator: "."),
        expected: expected,
        actual: actual,
        nextSafeAction: nextSafeAction
      )
    }

    func validateDeclaredRelationships(_ module: TLASpec, path: [String]) throws {
      let parameterNames = module.formalParameters.map(\.name)
      if parameterNames.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
        throw diagnostic(.invalidFormalModuleParameter, path: path + ["parameters"], expected: "a non-empty formal parameter", actual: "an empty parameter name", nextSafeAction: "Name the formal parameter, then compile again.")
      }
      if let duplicate = Self.firstDuplicate(in: parameterNames) {
        throw diagnostic(.duplicateFormalModuleParameter, path: path + ["parameters", duplicate], expected: "one formal parameter named '\(duplicate)'", actual: "multiple formal parameters", nextSafeAction: "Rename or remove the duplicate parameter, then compile again.")
      }
      let importNames = module.imports.map(\.name)
      var sourceByImportName: [String: CompilationIdentity] = [:]
      for imported in module.imports {
        let source = imported.compilationIdentity
        if let firstSource = sourceByImportName[imported.name] {
          guard firstSource == source else {
            throw diagnostic(
              .conflictingFormalModuleSource,
              path: path + ["imports", imported.name],
              expected: "one canonical source for module '\(imported.name)'",
              actual: "multiple distinct canonical sources",
              nextSafeAction: "Rename one module or import the same canonical source, then compile again."
            )
          }
          throw diagnostic(
            .duplicateFormalModuleImport,
            path: path + ["imports", imported.name],
            expected: "one import relationship for '\(imported.name)'",
            actual: "multiple import relationships",
            nextSafeAction: "Keep one import relationship for the module, then compile again."
          )
        }
        sourceByImportName[imported.name] = source
      }

      let configurationNames = module.importConfigurations.map(\.moduleName)
      if let duplicate = Self.firstDuplicate(in: configurationNames) {
        throw diagnostic(
          .duplicateFormalModuleConfiguration,
          path: path + ["configurations", duplicate],
          expected: "one configuration for imported module '\(duplicate)'",
          actual: "multiple configurations",
          nextSafeAction: "Merge the replacement bindings into one configuration, then compile again."
        )
      }
      for configuration in module.importConfigurations {
        guard importNames.contains(configuration.moduleName) else {
          throw diagnostic(
            .missingFormalModuleConfigurationTarget,
            path: path + ["configurations", configuration.moduleName],
            expected: "a declared import named '\(configuration.moduleName)'",
            actual: "no matching import",
            nextSafeAction: "Import the configured module or remove the configuration, then compile again."
          )
        }
        if let duplicate = Self.firstDuplicate(in: configuration.replacements.map(\.operatorName)) {
          throw diagnostic(
            .duplicateFormalModuleReplacement,
            path: path + ["configurations", configuration.moduleName, duplicate],
            expected: "one replacement binding for '\(duplicate)'",
            actual: "multiple replacement bindings",
            nextSafeAction: "Keep one replacement binding for the operator, then compile again."
          )
        }
        guard let target = module.imports.first(where: { $0.name == configuration.moduleName }) else { continue }
        let targetSymbols = Self.moduleInterfaceSymbols(of: try target.loweredSourceModel())
        for replacement in configuration.replacements where replacement.operatorName.isEmpty || !targetSymbols.contains(replacement.operatorName) {
          throw diagnostic(.unresolvedFormalModuleReplacement, path: path + ["configurations", configuration.moduleName, replacement.operatorName], expected: "a structural interface symbol of '\(target.name)'", actual: "an unresolved replacement name", nextSafeAction: "Configure a formal parameter or free module symbol, then compile again.")
        }
      }

      if let instance = module.moduleInstances.first(where: {
        $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      }) {
        throw diagnostic(
          .invalidFormalModuleInstanceNamespace,
          path: path + ["instances"],
          expected: "a non-empty instance namespace",
          actual: "an empty namespace for module '\(instance.module.name)'",
          nextSafeAction: "Give the instance a namespace, then compile again."
        )
      }
      if let duplicate = Self.firstDuplicate(in: module.moduleInstances.map(\.name)) {
        throw diagnostic(
          .duplicateFormalModuleInstanceNamespace,
          path: path + ["instances", duplicate],
          expected: "one named instance namespace '\(duplicate)'",
          actual: "multiple instances share that namespace",
          nextSafeAction: "Rename or remove the duplicate instance, then compile again."
        )
      }
      for instance in module.moduleInstances {
        let arguments = module.instanceArguments(for: instance).map(\.parameter)
        if let duplicate = Self.firstDuplicate(in: arguments) {
          throw diagnostic(
            .duplicateFormalModuleArgument,
            path: path + ["instances", instance.name, duplicate],
            expected: "one binding for parameter '\(duplicate)'",
            actual: "multiple bindings",
            nextSafeAction: "Keep one argument for the parameter, then compile again."
          )
        }
        let target = try instance.module.loweredSourceModel()
        let declared = Set(target.formalParameters.map(\.name))
          .union(target.variables.map(\.name))
        if let invalid = arguments.first(where: { $0.isEmpty || !declared.contains($0) }) {
          throw diagnostic(
            .invalidFormalModuleArgument,
            path: path + ["instances", instance.name, invalid],
            expected: "a declared non-empty parameter of '\(instance.module.name)'",
            actual: invalid.isEmpty ? "an empty parameter name" : "an undeclared parameter",
            nextSafeAction: "Bind only declared module parameters, then compile again."
          )
        }
      }
    }

    // One node for each module name and canonical source, numbered in the order they are met. A module
    // that does not lower is a node of its own with no relationships: the search reports it if it gets there.
    struct Source: Hashable {
      let name: String
      let identity: CompilationIdentity
    }
    struct Link {
      let from: Int
      let toModule: String
      let label: [String]
      let kind: EdgeKind
    }
    var modules: [Result<TLASpec, any Error>] = []
    var numbers: [Source: Int] = [:]
    func number(_ sourceModule: TLASpec) -> Int {
      let lowered = Result { try sourceModule.loweredSourceModel() }
      if case .success(let module) = lowered {
        let source = Source(name: module.name, identity: module.compilationIdentity)
        if let known = numbers[source] { return known }
        numbers[source] = modules.count + 1
      }
      modules.append(lowered)
      return modules.count
    }
    _ = number(root)
    var successors: [[Int]] = []
    var links: [Link] = []
    while successors.count < modules.count {
      let node = successors.count + 1
      guard case .success(let module) = modules[node - 1] else {
        successors.append([])
        continue
      }
      var targets: [Int] = []
      for imported in module.imports {
        let configuration = module.importConfigurations.first { $0.moduleName == imported.name }
        links.append(Link(from: node, toModule: imported.name, label: [imported.name],
          kind: .importModule(configuration: configuration)))
        targets.append(number(imported))
      }
      for instance in module.moduleInstances {
        links.append(Link(from: node, toModule: instance.module.name, label: [instance.name, instance.module.name],
          kind: .namedInstance(namespace: instance.name, arguments: module.instanceArguments(for: instance))))
        targets.append(number(instance.module))
      }
      successors.append(targets)
    }

    var machine = try PostOrderClosure.Machine.makeMachine(configuration: .init(successors: successors, roots: [1]))
    _ = try machine.runToCompletion(maximumSteps: machine.configuration.stepBound)

    // The search entered modules in this order; each one is lowered and checked when it is entered.
    var paths = [[String]](repeating: [], count: modules.count)
    func edgePath(_ position: Int) -> [String] {
      paths[links[position - 1].from - 1] + links[position - 1].label
    }
    var sourceByName: [String: CompilationIdentity] = [:]
    for node in machine.state.preorder {
      let foundBy = machine.state.foundBy[node - 1]
      let path = foundBy == 0 ? [root.name] : edgePath(foundBy)
      paths[node - 1] = path
      let module = try modules[node - 1].get()
      try validateDeclaredRelationships(module, path: path)
      guard sourceByName[module.name] == nil else {
        throw diagnostic(
          .conflictingFormalModuleSource,
          path: path,
          expected: "one canonical source for module '\(module.name)'",
          actual: "a second source with the same module name",
          nextSafeAction: "Rename one module or import the same canonical source, then compile again."
        )
      }
      sourceByName[module.name] = module.compilationIdentity
    }
    if let closing = machine.state.edges.last, !machine.state.cycle.isEmpty {
      let names = try machine.state.cycle.map { try modules[$0 - 1].get().name }
      throw diagnostic(
        .cyclicFormalModule,
        path: edgePath(closing),
        expected: "an acyclic formal module graph",
        actual: names.joined(separator: " -> "),
        nextSafeAction: "Break the import or instance cycle, then compile again."
      )
    }
    let entries = try machine.state.order.enumerated().map { ordinal, node in
      Entry(id: .init(ordinal: ordinal), module: try modules[node - 1].get(), owningRoot: root.name,
        structuralPath: paths[node - 1])
    }
    let edges = try machine.state.edges.map { position in
      Edge(owningRoot: root.name, fromModule: try modules[links[position - 1].from - 1].get().name,
        toModule: links[position - 1].toModule, structuralPath: edgePath(position), kind: links[position - 1].kind)
    }
    try Self.validateImportedSymbols(entries: entries, edges: edges, diagnostic: diagnostic)
    guard let rootEntry = entries.last else {
      throw diagnostic(
        .emptyFormalModuleClosure,
        path: [root.name],
        expected: "the root module in the linked closure",
        actual: "an empty closure",
        nextSafeAction: "Compile the source model again."
      )
    }
    return FormalModuleClosure(
      root: rootEntry,
      entries: entries,
      edges: edges,
      linkedOperators: Self.makeLinkedOperatorPlan(root: rootEntry, entries: entries, edges: edges)
    )
  }

  private static func firstDuplicate(in names: [String]) -> String? {
    var seen: Set<String> = []
    return names.first { !seen.insert($0).inserted }
  }

  private static func moduleInterfaceSymbols(of module: TLASpec) -> Set<String> {
    var symbols = Set(module.formalParameters.map(\.name))
    var moduleDeclarations = Set(module.variables.map(\.name))
      .union(module.constants.map(\.name))
      .union(module.recursiveFuncs.map(\.name))
      .union(module.formalOperatorDefinitions.map(\.name))
    if !module.variables.isEmpty || !module.actions.isEmpty {
      moduleDeclarations.formUnion(["Init", "Next", "Spec"])
    }

    func actionFreeNames(_ action: ActionExpr) -> Set<String> {
      switch action {
      case .assign(_, let value), .guard_(let value), .authoredGuard(let value, _):
        return value.freeVariableNames
      case .unchanged:
        return []
      case .existsAction(let name, let set, let body):
        return set.freeVariableNames.union(actionFreeNames(body).subtracting([name]))
      case .ifElse(let condition, let then, let otherwise):
        return condition.freeVariableNames
          .union(actionFreeNames(then))
          .union(actionFreeNames(otherwise))
      case .define(let name, let value, let body):
        return value.freeVariableNames.union(actionFreeNames(body).subtracting([name]))
      case .and(let lhs, let rhs), .or(let lhs, let rhs):
        return actionFreeNames(lhs).union(actionFreeNames(rhs))
      }
    }

    var freeNames = module.variables.reduce(into: Set<String>()) { names, variable in
      switch variable.initialization {
      case .value: break
      case .expression(let expression), .memberOf(let expression):
        names.formUnion(expression.freeVariableNames)
      }
    }
    for action in module.actions {
      freeNames.formUnion(actionFreeNames(action.body).subtracting(Set(action.bindings.map(\.name))))
    }
    module.invariants.forEach { freeNames.formUnion($0.body.freeVariableNames) }
    module.reachabilityProperties.forEach { freeNames.formUnion($0.body.freeVariableNames) }
    for temporal in module.temporalProperties {
      let scoped = temporal.bindings.reversed().reduce(StateExpr.tupleLiteral(temporal.expr.predicates)) { body, binding in
        .forAll(binding.domain, binding.name, body)
      }
      freeNames.formUnion(scoped.freeVariableNames)
    }
    module.constraints.forEach { freeNames.formUnion($0.expression.freeVariableNames) }
    module.assumptions.forEach { freeNames.formUnion($0.expression.freeVariableNames) }
    for function in module.recursiveFuncs {
      freeNames.formUnion(function.body.freeVariableNames.subtracting(Set(function.params)))
    }
    for definition in module.formalOperatorDefinitions {
      freeNames.formUnion(definition.body.freeVariableNames.subtracting(Set(definition.parameters.map(\.name))))
    }
    symbols.formUnion(freeNames.subtracting(moduleDeclarations))
    return symbols
  }

  private static func validateImportedSymbols(
    entries: [Entry],
    edges: [Edge],
    diagnostic: (
      CompilationDiagnostic.Code, [String], String, String, String
    ) -> CompilationDiagnostic
  ) throws {
    // Modules numbered in entry order, which is dependency order; a relationship to a module that is
    // not an earlier entry shows nothing.
    let numbers = Dictionary(entries.enumerated().map { ($1.module.name, $0 + 1) }) { _, last in last }
    let importsByModule = Dictionary(grouping: edges) { $0.fromModule }
    var related: [[Edge]] = []
    let scopes = entries.enumerated().map { offset, entry -> SymbolScope in
      let kept = importsByModule[entry.module.name, default: []].filter { edge in
        numbers[edge.toModule].map { $0 <= offset } ?? false
      }
      related.append(kept)
      return SymbolScope(
        locals: entry.module.recursiveFuncs.map(\.name) + entry.module.formalOperatorDefinitions.map(\.name),
        relationships: kept.compactMap { edge -> (module: Int, namespace: String?)? in
          guard let module = numbers[edge.toModule] else { return nil }
          if case .namedInstance(let namespace, _) = edge.kind { return (module, namespace) }
          return (module, nil)
        }
      )
    }
    switch try firstSymbolClash(scopes) {
    case nil:
      return
    case .local(let module, let duplicate):
      throw diagnostic(
        .duplicateFormalModuleSymbol,
        entries[module - 1].structuralPath + [duplicate],
        "one local symbol named '\(duplicate)'",
        "multiple local declarations",
        "Rename or remove the duplicate declaration, then compile again."
      )
    case .relationship(let module, let index, let duplicate):
      let edge = related[module - 1][index - 1]
      if case .namedInstance = edge.kind {
        throw diagnostic(
          .duplicateFormalModuleSymbol,
          edge.structuralPath,
          "one visible symbol named '\(duplicate)'",
          "a local or imported symbol has the same qualified name",
          "Rename the instance or conflicting symbol, then compile again."
        )
      }
      throw diagnostic(
        .duplicateFormalModuleSymbol,
        edge.structuralPath,
        "one visible imported symbol named '\(duplicate)'",
        "multiple imports expose that symbol",
        "Qualify one relationship with an instance or remove the ambiguous import, then compile again."
      )
    }
  }

  /// One module of the symbol fold: its local symbols in declaration order, and each relationship's
  /// module (numbered from one in dependency order) and namespace, nil for an import.
  struct SymbolScope: Sendable, CustomStringConvertible {
    let locals: [String]
    let relationships: [(module: Int, namespace: String?)]

    var description: String { "\(locals) \(relationships)" }
  }

  /// The first symbol a module shows twice: a local symbol declared twice, or a symbol that relationship
  /// `index` of the module (from one) makes visible again.
  enum SymbolClash: Sendable, Equatable {
    case local(module: Int, name: String)
    case relationship(module: Int, index: Int, name: String)
  }

  /// The `VisibleSymbols` configuration for `scopes`, and the name of each atom. A name is split at
  /// each `!` into atoms, so two symbols are equal exactly when their names are.
  static func symbolConfiguration(_ scopes: [SymbolScope]) -> (configuration: VisibleSymbols.Configuration, atoms: [String]) {
    var atoms: [String] = []
    var atomNumbers: [String: Int] = [:]
    // Chain one is empty: an import qualifies nothing.
    var chains: [[Int]] = [[]]
    func chain(_ name: String) -> Int {
      chains.append(name.split(separator: "!", omittingEmptySubsequences: false).map { part in
        if let known = atomNumbers[String(part)] { return known }
        atoms.append(String(part))
        atomNumbers[String(part)] = atoms.count
        return atoms.count
      })
      return chains.count
    }
    let locals = scopes.map { $0.locals.map(chain) }
    let edges = scopes.map { scope in
      scope.relationships.map { (module: $0.module, chain: $0.namespace.map(chain) ?? 1) }
    }
    return (.init(atomCount: atoms.count, chains: chains, locals: locals, edges: edges), atoms)
  }

  /// Folds the symbols each module shows, in dependency order, with the generated `VisibleSymbols`
  /// machine, and returns the first clash.
  static func firstSymbolClash(_ scopes: [SymbolScope]) throws -> SymbolClash? {
    let (configuration, atoms) = symbolConfiguration(scopes)
    var machine = try VisibleSymbols.Machine.makeMachine(configuration: configuration)
    _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
    let state = machine.state
    guard state.clash > 0 else { return nil }
    func name(_ symbol: Int) -> String {
      guard symbol > atoms.count else { return atoms[symbol - 1] }
      return name(state.pairAtoms[symbol - atoms.count - 1]) + "!" + name(state.pairSymbols[symbol - atoms.count - 1])
    }
    guard state.fromEdge else { return .local(module: state.module, name: name(state.clash)) }
    return .relationship(module: state.module, index: state.edge - configuration.edgeOffsets[state.module - 1],
      name: name(state.clash))
  }
}

/// An actual expression supplied to a parameter of a named module instance.
public struct ModuleArgument: Sendable, Equatable {
  public let parameter: String
  public let value: StateExpr

  public init(_ parameter: String, value: some StateExprConvertible) {
    self.parameter = parameter
    self.value = value.stateExpr
  }

  package init(_ parameter: String, expression: StateExpr) {
    self.parameter = parameter
    self.value = expression
  }
}

/// A named TLA+ module instance.
///
/// `Instance("CC", of: ClientCentric.module)` exports as
/// `CC == INSTANCE ClientCentric` and exposes operators through a namespace
/// such as `CC!Check`.
public struct FormalModuleInstance: SpecComponent, Sendable, Equatable {
  public let name: String
  public let module: TLASpec
  public let arguments: [ModuleArgument]
  public let plusCalPhase: AuthoredPlusCalDeclarationPhase
  public let plusCalDependencies: [String]

  public init(
    _ name: String,
    of module: TLASpec,
    with arguments: [ModuleArgument] = [],
    plusCalPhase: AuthoredPlusCalDeclarationPhase = .prelude,
    dependsOn: [String] = []
  ) {
    self.name = name
    self.module = module
    self.arguments = arguments
    self.plusCalPhase = plusCalPhase
    self.plusCalDependencies = dependsOn
  }

  public static func == (lhs: FormalModuleInstance, rhs: FormalModuleInstance) -> Bool {
    lhs.name == rhs.name && lhs.module.name == rhs.module.name && lhs.arguments == rhs.arguments
      && lhs.plusCalPhase == rhs.plusCalPhase && lhs.plusCalDependencies == rhs.plusCalDependencies
  }

  package var reference: FormalModuleInstanceReference {
    .init(instance: self)
  }

  /// References one operator through this instance's TLA+ namespace.
  ///
  /// The expression exports as `Name!Operator(...)` and the checker resolves
  /// it against this instance's separately declared module.
  public func call(_ operatorName: String, _ arguments: StateExpr...) -> StateExpr {
    .recursiveCall("\(name)!\(operatorName)", arguments)
  }
}

/// A source-model reference to one declared module instance.
package struct FormalModuleInstanceReference: Sendable, Equatable {
  let namespace: String

  init(instance: FormalModuleInstance) {
    self.namespace = instance.name
  }

  func resolves(_ instance: FormalModuleInstance) -> Bool {
    namespace == instance.name
  }
}

/// Applies a formal value operator by its TLA+ name while retaining its result type.
///
/// The operator name and arguments remain in `StateExpr` for binding,
/// evaluation, and TLA+ emission.
public func FormalCall<Result: TLAValueType>(
  _ name: String
) -> Expr<Result> {
  Expr(.operatorApplication(.reference(name, arity: 0), []))
}

/// Applies a nullary formal operator with an explicit result-type witness.
///
/// This form is for a formal value nested in an otherwise uncontextualized
/// expression, such as an imported predicate argument.
public func FormalCall<Result: TLAValueType>(
  as _: Result.Type,
  _ name: String
) -> Expr<Result> {
  checkedImportedRecord(FormalCall(name))
}

public func FormalCall<Result: TLAValueType, Value: StateExprConvertible>(
  _ name: String,
  _ value: Value
) -> Expr<Result> {
  Expr(.operatorApplication(.reference(name, arity: 1), [.value(value.stateExpr)]))
}

public func FormalCall<Result: TLAValueType, Value: StateExprConvertible>(
  as _: Result.Type,
  _ name: String,
  _ value: Value
) -> Expr<Result> {
  checkedImportedRecord(FormalCall(name, value))
}

public func FormalCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  _ name: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  Expr(.operatorApplication(.reference(name, arity: 2), [
    .value(first.stateExpr), .value(second.stateExpr)
  ]))
}

/// Applies a binary formal operator with an explicit result-type witness.
public func FormalCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  as _: Result.Type,
  _ name: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  checkedImportedRecord(FormalCall(name, first, second))
}

private func checkedImportedRecord<Result: TLAValueType>(_ value: Expr<Result>) -> Expr<Result> {
  guard case .record = Result.formalValueShape else { return value }
  return Expr(.assertView(value.stateExpr, Result.formalValueShape))
}

/// Applies an executable formal operator exported by a named `INSTANCE`.
///
/// The instance name remains an explicit source-level namespace in the
/// compiled expression.
public func ModuleCall<Result: TLAValueType>(
  _ instance: String,
  _ operatorName: String
) -> Expr<Result> {
  FormalCall("\(instance)!\(operatorName)")
}

public func ModuleCall<Result: TLAValueType, Value: StateExprConvertible>(
  _ instance: String,
  _ operatorName: String,
  _ value: Value
) -> Expr<Result> {
  FormalCall("\(instance)!\(operatorName)", value)
}

public func ModuleCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  _ instance: String,
  _ operatorName: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  FormalCall("\(instance)!\(operatorName)", first, second)
}

/// Applies a binary imported operator with an explicit result-type witness.
///
/// A record result validates its complete field shape before projection.
public func ModuleCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  as _: Result.Type,
  _ instance: String,
  _ operatorName: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  FormalCall(as: Result.self, "\(instance)!\(operatorName)", first, second)
}

public struct ImportDecl: SpecComponent {
  public let module: TLASpec
  public let configuration: FormalModuleConfiguration?

  init(_ module: TLASpec, configuring configuration: FormalModuleConfiguration? = nil) {
    self.module = module
    self.configuration = configuration
  }
}

// swiftlint:disable:next identifier_name
public func Import(_ module: TLASpec) -> ImportDecl { ImportDecl(module) }

// swiftlint:disable:next identifier_name
public func Import(
  _ module: TLASpec,
  configuring configuration: FormalModuleConfiguration
) -> ImportDecl {
  ImportDecl(module, configuring: configuration)
}

// swiftlint:disable identifier_name
/// Adds a named, source-level TLA+ `INSTANCE` declaration.
public func Instance(
  _ name: String,
  of module: TLASpec,
  with arguments: [ModuleArgument] = [],
  plusCalPhase: AuthoredPlusCalDeclarationPhase = .prelude,
  dependsOn: [String] = []
) -> FormalModuleInstance {
  FormalModuleInstance(name, of: module, with: arguments, plusCalPhase: plusCalPhase, dependsOn: dependsOn)
}
// swiftlint:enable identifier_name
