import 'dart:io';

/// What the test generator needs to know about one feature in
/// `lib/features/<name>/`, read from the generated code so the tests match
/// whatever architecture and state management produced it.
class FeatureInfo {
  FeatureInfo(this.name);

  final String name;
  final models = <ModelInfo>[];
  final stateHolders = <StateHolderInfo>[];
  final screens = <ScreenInfo>[];
  CleanLayers? clean;
}

class FieldInfo {
  const FieldInfo(this.name, this.jsonKey, this.type);

  final String name;
  final String jsonKey;
  final String type;

  /// A literal of [type] for test data.
  String get sampleValue => switch (type.replaceAll('?', '')) {
        'int' => '1',
        'double' || 'num' => '1.5',
        'bool' => 'true',
        _ => "'test-$name'",
      };
}

class ModelInfo {
  ModelInfo({
    required this.className,
    required this.importPath,
    required this.fileStem,
    required this.fields,
    this.entity,
  });

  final String className;
  final String importPath;
  final String fileStem;
  final List<FieldInfo> fields;
  final ClassRef? entity;
}

class ClassRef {
  const ClassRef(this.className, this.importPath);

  final String className;
  final String importPath;
}

/// Clean Architecture data and domain layers of a feature.
class CleanLayers {
  CleanLayers({
    required this.model,
    required this.dataSourceClass,
    required this.dataSourceImportPath,
    required this.repositoryClass,
    required this.repositoryImportPath,
    required this.repositoryImplClass,
    required this.repositoryImplImportPath,
    this.useCasesImportPath,
    this.getAllUseCase,
    this.getByIdUseCase,
  });

  final ModelInfo model;
  final String dataSourceClass;
  final String dataSourceImportPath;
  final String repositoryClass;
  final String repositoryImportPath;
  final String repositoryImplClass;
  final String repositoryImplImportPath;
  final String? useCasesImportPath;
  final String? getAllUseCase;
  final String? getByIdUseCase;
}

enum StateHolderKind { bloc, changeNotifier, riverpod, getx, mobx, plain, redux }

class StateHolderInfo {
  StateHolderInfo({
    required this.kind,
    required this.className,
    required this.importPath,
    required this.fileStem,
    this.providerName,
    this.redux,
  });

  final StateHolderKind kind;
  final String className;
  final String importPath;
  final String fileStem;
  final String? providerName;
  final ReduxSlice? redux;
}

class ReduxSlice {
  ReduxSlice({
    required this.prefix,
    required this.state,
    required this.reducer,
    required this.middlewareFactory,
    required this.actionsImportPath,
    required this.reducerImportPath,
    required this.stateImportPath,
    required this.middlewareImportPath,
  });

  final String prefix;
  final String state;
  final String reducer;
  final String middlewareFactory;
  final String actionsImportPath;
  final String reducerImportPath;
  final String stateImportPath;
  final String middlewareImportPath;
}

class ScreenInfo {
  ScreenInfo({
    required this.className,
    required this.importPath,
    required this.fileStem,
    this.title,
  });

  final String className;
  final String importPath;
  final String fileStem;
  final String? title;
}

/// Reads every feature under `<projectName>/lib/features/`.
List<FeatureInfo> scanFeatures(String projectName) {
  final root = Directory('$projectName/lib/features');
  if (!root.existsSync()) return const [];
  final features = root.listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return [for (final dir in features) _scanFeature(projectName, dir)];
}

FeatureInfo _scanFeature(String projectName, Directory dir) {
  final name = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
  final feature = FeatureInfo(name);
  final libPrefix = '$projectName/lib/';

  final files = dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  String importPath(File file) =>
      file.path.replaceAll(r'\', '/').substring(libPrefix.length);
  String stem(File file) =>
      file.uri.pathSegments.last.replaceAll('.dart', '');
  String? classIn(String source, RegExp pattern) =>
      pattern.firstMatch(source)?.group(1);

  final sources = {for (final f in files) f: f.readAsStringSync()};
  File? fileWhere(bool Function(String path, String source) test) {
    for (final entry in sources.entries) {
      if (test(entry.key.path.replaceAll(r'\', '/'), entry.value)) {
        return entry.key;
      }
    }
    return null;
  }

  // Entities (Clean Architecture).
  final entityFile = fileWhere((p, _) => p.contains('/domain/entities/'));
  final entity = entityFile == null
      ? null
      : classIn(sources[entityFile]!, RegExp(r'class (\w+)'));
  final entityRef =
      entity == null ? null : ClassRef(entity, importPath(entityFile!));

  // Models: classes with fromJson.
  for (final entry in sources.entries) {
    final path = entry.key.path.replaceAll(r'\', '/');
    if (!path.contains('/models/')) continue;
    final source = entry.value;
    final className = classIn(source, RegExp(r'class (\w+)'));
    if (className == null || !source.contains('$className.fromJson(')) continue;

    final typeSource =
        '$source\n${entityFile == null ? '' : sources[entityFile]!}';
    final fields = [
      for (final m in RegExp(r"(\w+): json\['(\w+)'\]").allMatches(source))
        FieldInfo(
          m[1]!,
          m[2]!,
          RegExp('final (\\w+\\??) ${m[1]};').firstMatch(typeSource)?.group(1) ??
              RegExp('required (\\w+\\??) ${m[1]}\\b').firstMatch(source)?.group(1) ??
              'String',
        ),
    ];
    if (fields.isEmpty) continue;
    final hasFromEntity = source.contains('$className.fromEntity(');
    feature.models.add(ModelInfo(
      className: className,
      importPath: importPath(entry.key),
      fileStem: stem(entry.key),
      fields: fields,
      entity: hasFromEntity ? entityRef : null,
    ));
  }

  // Clean Architecture layers.
  final dataSourceFile = fileWhere((p, _) => p.contains('/data/datasources/'));
  final repositoryFile =
      fileWhere((p, _) => p.contains('/domain/repositories/'));
  final repositoryImplFile =
      fileWhere((p, _) => p.contains('/data/repositories/'));
  final useCaseFile = fileWhere((p, _) => p.contains('/domain/usecases/'));
  final cleanModel = feature.models
      .where((m) => m.importPath.contains('/data/models/') && m.entity != null)
      .firstOrNull;
  if (dataSourceFile != null &&
      repositoryFile != null &&
      repositoryImplFile != null &&
      cleanModel != null) {
    final useCases = useCaseFile == null ? '' : sources[useCaseFile]!;
    feature.clean = CleanLayers(
      model: cleanModel,
      dataSourceClass:
          classIn(sources[dataSourceFile]!, RegExp(r'abstract class (\w+)'))!,
      dataSourceImportPath: importPath(dataSourceFile),
      repositoryClass:
          classIn(sources[repositoryFile]!, RegExp(r'abstract class (\w+)'))!,
      repositoryImportPath: importPath(repositoryFile),
      repositoryImplClass:
          classIn(sources[repositoryImplFile]!, RegExp(r'class (\w+)'))!,
      repositoryImplImportPath: importPath(repositoryImplFile),
      useCasesImportPath: useCaseFile == null ? null : importPath(useCaseFile),
      getAllUseCase: RegExp(r'class (Get\w+?)UseCase \{[^}]*execute\(\)')
          .firstMatch(useCases)
          ?.let((m) => '${m[1]}UseCase'),
      getByIdUseCase: classIn(useCases, RegExp(r'class (Get\w+ByIdUseCase)')),
    );
  }

  // State holders.
  for (final entry in sources.entries) {
    final path = entry.key.path.replaceAll(r'\', '/');
    if (RegExp(r'/(models|views|pages|widgets|data|domain)/').hasMatch(path)) {
      continue;
    }
    final source = entry.value;
    final file = entry.key;

    final riverpod = _riverpodNotifier(source);
    StateHolderInfo holder(StateHolderKind kind, String className,
            {String? providerName}) =>
        StateHolderInfo(
          kind: kind,
          className: className,
          importPath: importPath(file),
          fileStem: stem(file),
          providerName: providerName,
        );

    final bloc = RegExp(r'class ((\w+)Bloc) extends Bloc<\2Event, \2State>')
        .firstMatch(source);
    if (bloc != null &&
        file.path.endsWith('_bloc.dart') &&
        source.contains('on<${bloc[2]}Fetch>')) {
      feature.stateHolders.add(holder(StateHolderKind.bloc, bloc[1]!));
    } else if (riverpod != null && source.contains('Future<void> fetchData')) {
      feature.stateHolders.add(holder(
        StateHolderKind.riverpod,
        riverpod.className,
        providerName: riverpod.providerName,
      ));
    } else if (classIn(source, RegExp(r'class (\w+) extends GetxController'))
        case final name? when source.contains('Future<void> fetchData')) {
      feature.stateHolders.add(holder(StateHolderKind.getx, name));
    } else if (classIn(source, RegExp(r'class (\w+) extends ChangeNotifier'))
        case final name? when source.contains('Future<void> fetchData')) {
      feature.stateHolders.add(holder(StateHolderKind.changeNotifier, name));
    } else if (classIn(source, RegExp(r'class (\w+) = _\w+ with _\$\w+;'))
        case final name? when source.contains('Future<void> fetchData')) {
      feature.stateHolders.add(holder(StateHolderKind.mobx, name));
    } else if (classIn(source, RegExp(r'class (\w+) \{'))
        case final name?
        when source.contains('Future<void> fetchData') &&
            source.contains('bool isLoading = false;')) {
      feature.stateHolders.add(holder(StateHolderKind.plain, name));
    }
  }

  // Redux slices: reducer, actions, state and middleware files.
  final reducerFile = fileWhere((p, s) =>
      p.contains('/reducers/') && RegExp(r'\w+ \w+Reducer\(').hasMatch(s));
  final actionsFile = fileWhere((p, _) => p.contains('/actions/'));
  final stateFile = fileWhere((p, _) => p.contains('/state/'));
  final middlewareFile = fileWhere((p, _) => p.contains('/middleware/'));
  if (reducerFile != null &&
      actionsFile != null &&
      stateFile != null &&
      middlewareFile != null) {
    final reducer = RegExp(r'(\w+) (\w+Reducer)\(')
        .firstMatch(sources[reducerFile]!)!;
    final prefix = RegExp(r'class (\w+)FetchAction\b')
        .firstMatch(sources[actionsFile]!)
        ?.group(1);
    final factory = RegExp(r'(create\w+Middleware)\(')
        .firstMatch(sources[middlewareFile]!)
        ?.group(1);
    if (prefix != null && factory != null) {
      feature.stateHolders.add(StateHolderInfo(
        kind: StateHolderKind.redux,
        className: reducer[1]!,
        importPath: importPath(reducerFile),
        fileStem: '${name}_redux',
        redux: ReduxSlice(
          prefix: prefix,
          state: reducer[1]!,
          reducer: reducer[2]!,
          middlewareFactory: factory,
          actionsImportPath: importPath(actionsFile),
          reducerImportPath: importPath(reducerFile),
          stateImportPath: importPath(stateFile),
          middlewareImportPath: importPath(middlewareFile),
        ),
      ));
    }
  }

  // Screens: pages (Clean) or views (MVVM/MVC) with a const constructor.
  for (final entry in sources.entries) {
    final path = entry.key.path.replaceAll(r'\', '/');
    if (!RegExp(r'/(pages|views)/').hasMatch(path)) continue;
    final source = entry.value;
    final match = RegExp(
      r'class (\w+) extends (?:StatelessWidget|StatefulWidget|ConsumerWidget|ConsumerStatefulWidget|GetView<\w+>)',
    ).firstMatch(source);
    if (match == null) continue;
    final className = match[1]!;
    if (!RegExp('const $className\\(\\{').hasMatch(source)) continue;
    feature.screens.add(ScreenInfo(
      className: className,
      importPath: importPath(entry.key),
      fileStem: stem(entry.key),
      title: RegExp(r"title: (?:const )?Text\('([^'$]+)'\)")
          .firstMatch(source)
          ?.group(1),
    ));
  }

  return feature;
}

/// A `@riverpod` / `@Riverpod(...)` notifier class in [source], with the
/// provider name riverpod_generator 3 gives it: `FooNotifier` and `Foo`
/// become `fooProvider`, `FooViewModel` becomes `fooViewModelProvider`.
({String className, String providerName})? _riverpodNotifier(String source) {
  final match = RegExp(r'@[Rr]iverpod\b[^\n]*\nclass (\w+) extends _\$\1\b')
      .firstMatch(source);
  if (match == null) return null;
  final className = match[1]!;
  final base = className.endsWith('Notifier') && className != 'Notifier'
      ? className.substring(0, className.length - 'Notifier'.length)
      : className;
  return (
    className: className,
    providerName: '${base[0].toLowerCase()}${base.substring(1)}Provider',
  );
}

extension<T extends Object> on T {
  R let<R>(R Function(T) f) => f(this);
}
