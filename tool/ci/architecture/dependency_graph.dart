import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'locator_values.dart';
import 'manifest.dart';
import 'widget_types.dart';

final class DartSource {
  DartSource(this.path, this.contents) {
    final result = parseString(
      content: contents,
      path: path,
      throwIfDiagnostics: false,
    );
    unit = result.unit;
    errors = result.errors.map((error) => error.toString()).toList();
    for (final directive in unit.directives) {
      if (directive is NamespaceDirective) {
        _add(directive.uri);
        for (final configuration in directive.configurations) {
          _add(configuration.uri);
        }
      } else if (directive is PartDirective) {
        _add(directive.uri);
      }
    }
  }

  final String path;
  final String contents;
  late final CompilationUnit unit;
  late final List<String> errors;
  final List<ImportEdge> edges = [];

  void _add(StringLiteral literal) {
    final uri = literal.stringValue;
    if (uri != null) edges.add(ImportEdge(uri, literal.offset));
  }

  int line(int offset) =>
      '\n'.allMatches(contents.substring(0, offset)).length + 1;
}

final class ImportEdge {
  const ImportEdge(this.uri, this.offset);
  final String uri;
  final int offset;
}

final class WorkspacePackage {
  WorkspacePackage(this.name, this.directory, this.spec);
  final String name;
  final String directory;
  final YamlMap spec;
}

/// Reads every import/export alternative; it does not select a platform branch.
/// SDK URIs are checked at their edge, not by parsing the SDK implementation.
final class DependencyGraph {
  DependencyGraph(this.root, this.manifest, this.violations) {
    _readPackages();
    _readPackageConfig();
  }

  final String root;
  final ArchitectureManifest manifest;
  final List<Violation> violations;
  final Map<String, WorkspacePackage> workspace = {};
  final Map<String, String> packageLibraries = {};
  final Map<String, DartSource> _sources = {};
  int _summaryEvaluations = 0;
  int _summaryTransfers = 0;

  /// Actual namespace work, for deterministic scalability regressions.
  ({int evaluations, int transfers}) get summaryWork =>
      (evaluations: _summaryEvaluations, transfers: _summaryTransfers);
  final Map<String, _NamespaceLibrary> _namespaceLibraries = {};
  final Map<String, Set<String>> _namespaceDependents = {};
  final Map<_SummaryKind, Map<String, _SummaryFacts>> _summaries = {};
  late final WidgetTypes _widgetTypes = WidgetTypes(
    unit: (path) => source(path).unit,
    resolve: resolve,
    framework: resolve(
      p.join(root, 'lib/main_v2.dart'),
      'package:flutter/src/widgets/framework.dart',
    ),
  );

  String relative(String path) => portable(p.relative(path, from: root));
  bool isLocal(String path) => p.isWithin(root, path);

  DartSource source(String path) => _sources.putIfAbsent(
    path,
    () => DartSource(path, File(path).readAsStringSync()),
  );

  Set<String> importedLocators(String path) =>
      _importedSummary(path, _SummaryKind.locator);

  Set<String> importedLookupHelpers(String path) =>
      _importedSummary(path, _SummaryKind.lookup);

  Set<String> importedHarnessNames(String path) =>
      _importedSummary(path, _SummaryKind.harness);

  Set<String> widgetDeclarationNames(String path) =>
      _widgetTypes.declarations(path);

  /// A library's dependencies are complete before its facts can be published.
  /// A later root may depend on this component, but cannot add dependencies to
  /// an already indexed library in the same static source snapshot.
  void _discoverNamespaces(String origin) {
    final discovered = <String, _NamespaceLibrary>{};
    final pending = [origin];
    while (pending.isNotEmpty) {
      final path = pending.removeLast();
      if (_namespaceLibraries.containsKey(path) ||
          discovered.containsKey(path)) {
        continue;
      }
      final unit = source(path).unit;
      final imports = _namespaceEdges(
        path,
        unit.directives.whereType<ImportDirective>(),
      );
      final exports = _namespaceEdges(
        path,
        unit.directives.whereType<ExportDirective>(),
      );
      final typedLocators = <String>{};
      final bindings = <String, AstNode>{};
      final harnessBindings = <String, Expression>{};
      for (final declaration in unit.declarations) {
        if (declaration is TopLevelVariableDeclaration) {
          for (final variable in declaration.variables.variables) {
            if (variable.initializer case final initializer?) {
              bindings[variable.name.lexeme] = initializer;
              harnessBindings[variable.name.lexeme] = initializer;
            }
            if (declaration.variables.type case final NamedType type
                when type.name.lexeme == 'GetIt') {
              typedLocators.add(variable.name.lexeme);
            }
          }
        } else if (declaration is FunctionDeclaration) {
          bindings[declaration.name.lexeme] = declaration.functionExpression;
        }
      }
      discovered[path] = _NamespaceLibrary(
        unit: unit,
        imports: imports,
        exports: exports,
        typedLocators: typedLocators,
        bindings: bindings,
        harnessBindings: harnessBindings,
      );
      pending.addAll([...imports, ...exports].map((edge) => edge.target));
    }
    // Keep a failed discovery from leaving a partially indexed component.
    _namespaceLibraries.addAll(discovered);
    for (final entry in discovered.entries) {
      for (final edge in [...entry.value.imports, ...entry.value.exports]) {
        _namespaceDependents
            .putIfAbsent(edge.target, () => <String>{})
            .add(entry.key);
      }
    }
  }

  List<_NamespaceEdge> _namespaceEdges(
    String path,
    Iterable<NamespaceDirective> directives,
  ) {
    final edges = <_NamespaceEdge>[];
    for (final directive in directives) {
      for (final uri in [
        directive.uri.stringValue,
        ...directive.configurations.map((item) => item.uri.stringValue),
      ]) {
        if (uri == null) continue;
        final target = resolve(path, uri);
        if (target == null || !isLocal(target)) continue;
        edges.add(
          _NamespaceEdge(
            target,
            directive.combinators.toList(),
            prefix: directive is ImportDirective
                ? directive.prefix?.name
                : null,
          ),
        );
      }
    }
    return edges;
  }

  Set<String> _importedSummary(String path, _SummaryKind kind) {
    final completed = _summaries.putIfAbsent(kind, () => {});
    final cached = completed[path];
    if (cached != null) return cached.imported;
    _discoverNamespaces(path);
    final working = {...completed};
    final queue = ListQueue<String>();
    final queued = <String>{};
    for (final library in _namespaceLibraries.keys) {
      if (completed.containsKey(library)) continue;
      working[library] = _SummaryFacts();
      queue.add(library);
      queued.add(library);
    }
    while (queue.isNotEmpty) {
      final library = queue.removeFirst();
      queued.remove(library);
      final node = _namespaceLibraries[library]!;
      final facts = working[library]!;
      _summaryEvaluations++;
      final imported = <String>{};
      for (final edge in node.imports) {
        _summaryTransfers++;
        final visible = _visible(
          working[edge.target]!.exported,
          edge.combinators,
        );
        imported.addAll(
          visible.map(
            (name) => edge.prefix == null ? name : '${edge.prefix}.$name',
          ),
        );
      }
      if (kind != _SummaryKind.harness) {
        facts.local.addAll(node.typedLocators);
      }
      var changed = true;
      while (changed) {
        changed = false;
        final visible = {...facts.local, ...imported};
        if (kind == _SummaryKind.harness) {
          for (final binding in node.harnessBindings.entries) {
            if (_referencesHarness(binding.value, visible)) {
              changed = facts.local.add(binding.key) || changed;
            }
          }
        } else {
          final values = kind == _SummaryKind.locator
              ? LocatorValues(node.unit, visible)
              : null;
          for (final binding in node.bindings.entries) {
            if (kind == _SummaryKind.lookup
                ? _referencesLocator(binding.value, visible)
                : values!.escapes(binding.value)) {
              changed = facts.local.add(binding.key) || changed;
            }
          }
        }
      }
      // Re-exports form the public namespace; they never become local inputs.
      final public = facts.local.where((name) => !name.startsWith('_')).toSet();
      for (final edge in node.exports) {
        _summaryTransfers++;
        public.addAll(
          _visible(working[edge.target]!.exported, edge.combinators),
        );
      }
      facts.imported = Set<String>.unmodifiable(imported);
      final before = facts.exported.length;
      facts.exported.addAll(public);
      if (facts.exported.length == before) continue;
      for (final dependent
          in _namespaceDependents[library] ?? const <String>{}) {
        if (!completed.containsKey(dependent) && queued.add(dependent)) {
          queue.add(dependent);
        }
      }
    }
    // No partial fixed point survives an exception as a usable cached answer.
    completed.addAll(working);
    return completed[path]!.imported;
  }

  bool _referencesLocator(AstNode node, Set<String> names) {
    if (node is PrefixedIdentifier &&
        names.contains('${node.prefix.name}.${node.identifier.name}')) {
      return true;
    }
    if (node is SimpleIdentifier &&
        (node.name == 'GetIt' || names.contains(node.name))) {
      return true;
    }
    return node.childEntities.whereType<AstNode>().any(
      (child) => _referencesLocator(child, names),
    );
  }

  Set<String> _visible(Set<String> names, Iterable<Combinator> combinators) {
    var visible = {...names};
    for (final combinator in combinators) {
      if (combinator is ShowCombinator) {
        visible = visible.intersection(
          combinator.shownNames.map((item) => item.name).toSet(),
        );
      }
      if (combinator is HideCombinator) {
        visible.removeAll(combinator.hiddenNames.map((item) => item.name));
      }
    }
    return visible;
  }

  bool _referencesHarness(AstNode node, Set<String> names) {
    if (node is StringLiteral &&
        node.stringValue != null &&
        manifest.harnessNames.contains(
          ArchitectureManifest.normalizeHarness(node.stringValue!),
        )) {
      return true;
    }
    if (node is SimpleIdentifier && names.contains(node.name)) return true;
    if (node is PrefixedIdentifier &&
        (names.contains('${node.prefix.name}.${node.identifier.name}') ||
            manifest.harnessNames.contains(
              ArchitectureManifest.normalizeHarness(node.identifier.name),
            ))) {
      return true;
    }
    return node.childEntities.whereType<AstNode>().any(
      (child) => _referencesHarness(child, names),
    );
  }

  List<String> governedFiles() {
    final files = <String>[];
    for (final entrypoint in manifest.entrypoints) {
      if (!File(p.join(root, entrypoint)).existsSync()) {
        violations.add(
          Violation('scope', entrypoint, 'Required v2 entry point is missing.'),
        );
      }
    }
    for (final directory in ['lib', 'packages']) {
      final tree = Directory(p.join(root, directory));
      if (!tree.existsSync()) continue;
      for (final entity in tree.listSync(recursive: true, followLinks: false)) {
        final entityPath = relative(entity.path);
        if (RegExp(
          r'^packages/[^/]+/(?:\.dart_tool|build)(?:/|$)',
        ).hasMatch(entityPath)) {
          continue;
        }
        if (entity is Link) {
          final path = relative(entity.path);
          if (manifest.isGoverned(path) ||
              manifest.isGoverned('$path/') ||
              !manifest.isLegacy(path) &&
                  !manifest.isVendor(path) &&
                  (path.startsWith('lib/') ||
                      RegExp('^packages/[^/]+/?\u0024').hasMatch(path))) {
            violations.add(
              Violation(
                'scope',
                path,
                'Governed source may not be hidden behind a symlink.',
              ),
            );
          }
          continue;
        }
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final path = relative(entity.path);
        if (manifest.isGoverned(path)) {
          files.add(p.normalize(entity.absolute.path));
        } else if (_production(path) &&
            !manifest.isClassifiedProduction(path)) {
          violations.add(
            Violation(
              'scope',
              path,
              'Authored production path is not classified in the transitional manifest.',
            ),
          );
        }
      }
    }
    files.sort();
    return files;
  }

  bool _production(String path) =>
      path.startsWith('lib/') || RegExp('^packages/[^/]+/lib/').hasMatch(path);

  /// Each import is resolved once: every closure asks for the same ones, and
  /// the files do not change during a run.
  String? resolve(String importer, String uri) => (_resolved[importer] ??= {})
      .putIfAbsent(uri, () => _resolve(importer, uri));
  final Map<String, Map<String, String?>> _resolved = {};

  String? _resolve(String importer, String uri) {
    final parsed = Uri.tryParse(uri);
    if (parsed == null) return null;
    String? target;
    if (parsed.scheme == 'package') {
      final segments = parsed.pathSegments;
      if (segments.length < 2) return null;
      final library = packageLibraries[segments.first];
      if (library == null ||
          segments.any((part) => part == '..' || part == '.')) {
        return null;
      }
      target = p.joinAll([library, ...segments.skip(1)]);
      if (!p.isWithin(library, p.normalize(target))) return null;
    } else if (parsed.scheme.isEmpty &&
        !parsed.hasAuthority &&
        !p.isAbsolute(parsed.path)) {
      target = p.join(p.dirname(importer), parsed.toFilePath());
    }
    if (target == null) return null;
    final normalized = p.normalize(p.absolute(target));
    if (!File(normalized).existsSync()) return null;
    // A symlink must not turn a harmless-looking local path into an excluded leaf.
    return File(normalized).resolveSymbolicLinksSync();
  }

  _Place _place(String path) => _places.putIfAbsent(path, () {
    final local = isLocal(path);
    final name = local ? relative(path) : path;
    return _Place(
      name,
      local: local,
      legacy: local && manifest.isLegacy(name),
      governed: manifest.isGoverned(name),
      vendor: manifest.isVendor(name),
      dio: manifest.allowsDio(name),
      composition: manifest.isComposition(name),
    );
  });
  final Map<String, _Place> _places = {};

  void checkClosure(String origin) {
    final originPath = relative(origin);
    final fromFeature = manifest.isFeature(originPath);
    final fromCore = manifest.isCore(originPath);
    final visited = <(String, bool)>{};
    final queue = <(String, _Route, bool)>[
      (origin, _Route(null, originPath), manifest.allowsDio(originPath)),
    ];
    final emitted = <String>{};
    void fail(String rule, String message, _Route route, {int? line}) {
      final identity = '$rule|$message';
      if (!emitted.add(identity)) return;
      violations.add(
        Violation(
          rule,
          originPath,
          '$message Via ${route.steps.join(' → ')}.',
          line: line,
        ),
      );
    }

    while (queue.isNotEmpty) {
      final (path, route, throughNetwork) = queue.removeLast();
      if (!visited.add((path, throughNetwork))) continue;
      final at = _place(path);
      final localPath = at.name;
      if (at.legacy) {
        fail('legacy-import', 'New v2 code reaches retained v1 code', route);
        continue;
      }
      if (at.local && !at.governed && !at.vendor) {
        fail('scope', 'Dependency reaches unclassified local Dart code', route);
      }
      if (fromFeature && localPath.startsWith('packages/harness_')) {
        fail(
          'feature-harness',
          'Features must consume canonical ports, not harness packages',
          route,
        );
      }
      if (fromCore && at.local && !_coreLeaf(localPath)) {
        fail(
          'core-purity',
          'Core reaches app, transport or harness code',
          route,
        );
        continue;
      }
      final node = source(path);
      for (final edge in node.edges) {
        final uri = edge.uri;
        final edgeRoute = _Route(route, uri);
        if (uri.startsWith('package:dio/') && !throughNetwork && !at.dio) {
          fail(
            'dio-boundary',
            'Dio must be reached through a net/harness package',
            edgeRoute,
            line: path == origin ? node.line(edge.offset) : null,
          );
        }
        if (fromCore && !_pureUri(uri)) {
          fail(
            'core-purity',
            'Core reaches platform or protocol dependency $uri',
            edgeRoute,
            line: path == origin ? node.line(edge.offset) : null,
          );
        }
        if (at.local && at.governed) {
          if (uri.startsWith('package:dio/') && !at.dio) {
            fail(
              'dio-boundary',
              'Dio is allowed only in net/harness packages ($localPath)',
              edgeRoute,
              line: path == origin ? node.line(edge.offset) : null,
            );
          }
          if (uri.startsWith('package:get_it/') && !at.composition) {
            fail(
              'get-it-boundary',
              'get_it is allowed only in the composition root ($localPath)',
              edgeRoute,
              line: path == origin ? node.line(edge.offset) : null,
            );
          }
        }
        if (fromFeature && _harnessUri.hasMatch(uri)) {
          fail(
            'feature-harness',
            'Features reach harness import $uri',
            edgeRoute,
            line: path == origin ? node.line(edge.offset) : null,
          );
        }
        if (uri.startsWith('dart:')) continue;
        final resolved = resolve(path, uri);
        if (resolved == null) {
          fail(
            'unresolved-import',
            'Cannot prove dependency boundary for $uri',
            edgeRoute,
            line: path == origin ? node.line(edge.offset) : null,
          );
          continue;
        }
        if (at.local &&
            !_place(resolved).local &&
            Uri.parse(uri).scheme.isEmpty) {
          fail(
            'scope',
            'Relative dependency escapes the repository',
            edgeRoute,
          );
          continue;
        }
        queue.add((
          resolved,
          edgeRoute,
          throughNetwork || _place(resolved).dio,
        ));
      }
    }
  }

  static final _harnessUri = RegExp('^package:harness_[^/]+/');

  bool _coreLeaf(String path) =>
      path.startsWith('packages/codewalk_core/lib/') || manifest.isVendor(path);

  bool _pureUri(String uri) {
    if (uri.startsWith('dart:')) {
      return const {
        'dart:async',
        'dart:collection',
        'dart:convert',
        'dart:core',
        'dart:math',
        'dart:typed_data',
      }.contains(uri);
    }
    if (!uri.startsWith('package:')) return true;
    final name = Uri.parse(uri).pathSegments.first;
    return name != manifest.rootPackage &&
        name != 'codewalk_net' &&
        !name.startsWith('harness_') &&
        !name.startsWith('flutter') &&
        !const {
          'dio',
          'http',
          'web_socket_channel',
          'grpc',
          'ffi',
          'web',
        }.contains(name);
  }

  void _readPackages() {
    final rootSpec = _pubspec(p.join(root, 'pubspec.yaml'));
    if (rootSpec == null) return;
    if (rootSpec['name'] != manifest.rootPackage) {
      violations.add(
        const Violation(
          'workspace',
          'pubspec.yaml',
          'Root package name differs from the architecture manifest.',
        ),
      );
    }
    packageLibraries[manifest.rootPackage] = p.join(root, 'lib');
    final listed = rootSpec['workspace'];
    final entries = listed is YamlList
        ? listed.whereType<String>().toList()
        : <String>[];
    if (listed is! YamlList) {
      violations.add(
        const Violation(
          'workspace',
          'pubspec.yaml',
          'Root must declare an explicit pub workspace.',
        ),
      );
    }
    final packageTree = Directory(p.join(root, 'packages'));
    if (packageTree.existsSync()) {
      for (final entity in packageTree.listSync(followLinks: false)) {
        if (entity is! Directory) continue;
        final directory = p.basename(entity.path);
        if (!manifest.packagePrefixes.any(directory.startsWith)) continue;
        final specPath = p.join(entity.path, 'pubspec.yaml');
        final spec = _pubspec(specPath);
        if (spec == null) continue;
        final name = spec['name'];
        if (name is! String ||
            name != directory ||
            workspace.containsKey(name)) {
          violations.add(
            Violation(
              'workspace',
              relative(specPath),
              'Workspace package must have a unique name matching its directory.',
            ),
          );
          continue;
        }
        workspace[name] = WorkspacePackage(name, entity.path, spec);
        packageLibraries[name] = p.join(entity.path, 'lib');
        if (spec['resolution'] != 'workspace' ||
            !entries.contains('packages/$directory')) {
          violations.add(
            Violation(
              'workspace',
              relative(specPath),
              'Governed package must use resolution: workspace and an explicit root workspace entry.',
            ),
          );
        }
      }
    }
    for (final name in manifest.packageDependencies.keys) {
      if (!workspace.containsKey(name)) {
        violations.add(
          Violation(
            'workspace',
            'pubspec.yaml',
            'Required workspace package is missing: $name.',
          ),
        );
      }
    }
    for (final entry in entries) {
      if (entry != portable(p.normalize(entry)) ||
          p.isAbsolute(entry) ||
          entry.split('/').contains('..') ||
          !File(p.join(root, entry, 'pubspec.yaml')).existsSync()) {
        violations.add(
          Violation(
            'workspace',
            'pubspec.yaml',
            'Invalid explicit workspace entry: $entry.',
          ),
        );
      }
    }
    for (final package in workspace.values) {
      final path = relative(p.join(package.directory, 'pubspec.yaml'));
      final allowed = manifest.packageDependencies[package.name];
      if (allowed == null) {
        violations.add(
          Violation(
            'workspace',
            path,
            'Package dependency policy must be explicitly registered.',
          ),
        );
        continue;
      }
      final dependencies = package.spec['dependencies'];
      if (dependencies is! YamlMap) continue;
      for (final dependency in dependencies.entries) {
        final name = dependency.key.toString();
        if ((workspace.containsKey(name) || name == manifest.rootPackage) &&
            !allowed.contains(name)) {
          violations.add(
            Violation(
              'package-layering',
              path,
              '${package.name} may not depend on $name.',
            ),
          );
        }
        if (package.name == 'codewalk_core' &&
            !_pureUri('package:$name/library.dart')) {
          violations.add(
            Violation(
              'core-purity',
              path,
              'Core may not declare platform/protocol dependency $name.',
            ),
          );
        }
        final value = dependency.value;
        if (value is YamlMap && value['path'] is String) {
          final target = p.normalize(
            p.join(package.directory, value['path'] as String),
          );
          final targetSpec = _pubspec(p.join(target, 'pubspec.yaml'));
          if (targetSpec == null || targetSpec['name'] != name) {
            violations.add(
              Violation(
                'workspace',
                path,
                'Path dependency $name does not resolve to a package with the same name.',
              ),
            );
          }
        }
      }
    }
  }

  YamlMap? _pubspec(String path) {
    if (!File(path).existsSync()) {
      violations.add(
        Violation('workspace', relative(path), 'Required pubspec is missing.'),
      );
      return null;
    }
    final value = loadYaml(File(path).readAsStringSync());
    if (value is! YamlMap) {
      violations.add(
        Violation('workspace', relative(path), 'Pubspec must be a YAML map.'),
      );
      return null;
    }
    return value;
  }

  void _readPackageConfig() {
    final configFile = File(p.join(root, '.dart_tool', 'package_config.json'));
    if (!configFile.existsSync()) return;
    final config =
        jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
    for (final item in config['packages'] as List<dynamic>) {
      final package = item as Map<String, dynamic>;
      final name = package['name'] as String;
      if (packageLibraries.containsKey(name)) continue;
      final base = configFile.uri.resolve(package['rootUri'] as String);
      if (base.scheme == 'file') {
        packageLibraries[name] = p.normalize(
          p.join(
            base.toFilePath(),
            (package['packageUri'] as String?) ?? 'lib/',
          ),
        );
      }
    }
  }
}

/// What the manifest says of one file, asked once.
final class _Place {
  const _Place(
    this.name, {
    required this.local,
    required this.legacy,
    required this.governed,
    required this.vendor,
    required this.dio,
    required this.composition,
  });
  final String name;
  final bool local;
  final bool legacy;
  final bool governed;
  final bool vendor;
  final bool dio;
  final bool composition;
}

/// How a closure got to a file, spelled out only for a violation.
final class _Route {
  const _Route(this.from, this.step);
  final _Route? from;
  final String step;

  List<String> get steps => [...?from?.steps, step];
}

enum _SummaryKind { locator, lookup, harness }

final class _NamespaceEdge {
  const _NamespaceEdge(this.target, this.combinators, {this.prefix});
  final String target;
  final List<Combinator> combinators;
  final String? prefix;
}

final class _NamespaceLibrary {
  const _NamespaceLibrary({
    required this.unit,
    required this.imports,
    required this.exports,
    required this.typedLocators,
    required this.bindings,
    required this.harnessBindings,
  });
  final CompilationUnit unit;
  final List<_NamespaceEdge> imports;
  final List<_NamespaceEdge> exports;
  final Set<String> typedLocators;
  final Map<String, AstNode> bindings;
  final Map<String, Expression> harnessBindings;
}

final class _SummaryFacts {
  final local = <String>{};
  final exported = <String>{};
  Set<String> imported = const {};
}
