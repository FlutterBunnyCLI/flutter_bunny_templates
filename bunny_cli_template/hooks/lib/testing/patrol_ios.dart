import 'dart:io';

/// Adds Patrol's `RunnerUITests` UI test target to `ios/Runner.xcodeproj`,
/// following Patrol's iOS setup guide, so `patrol test` works on iOS without
/// opening Xcode:
///
/// - a UI Testing Bundle target built from `RunnerUITests/RunnerUITests.m`,
///   tested against Runner, with one build configuration per Runner
///   configuration (flavors included) on the same base .xcconfig
/// - `xcode_backend build` and `xcode_backend embed_and_thin` script phases
/// - the FlutterGeneratedPluginSwiftPackage product with Swift Package
///   Manager, or `inherit! :complete` in the Podfile with CocoaPods
/// - user script sandboxing off, and a non-parallel testable in every scheme
///
/// Returns false when the project doesn't look like `flutter create` output.
bool addPatrolUiTestTarget(String projectName, {required String bundleIdentifier}) {
  final pbxproj = File('$projectName/ios/Runner.xcodeproj/project.pbxproj');
  if (!pbxproj.existsSync()) return false;
  var content = pbxproj.readAsStringSync();
  if (content.contains('/* RunnerUITests */ = {')) return true;

  final runnerTarget = _match(
    content,
    RegExp(r'\t\t([0-9A-F]{24}) /\* Runner \*/ = \{\n\t\t\tisa = PBXNativeTarget;'),
  );
  final runnerConfigList = _match(
    content,
    RegExp(r'\t\t([0-9A-F]{24}) /\* Build configuration list for PBXNativeTarget "Runner" \*/ = \{'),
  );
  final project = _match(content, RegExp(r'\t\t([0-9A-F]{24}) /\* Project object \*/ = \{'));
  final mainGroup = _match(content, RegExp(r'\t\t\tmainGroup = ([0-9A-F]{24});'));
  final productsGroup = _match(
    content,
    RegExp(r'\t\t\tproductRefGroup = ([0-9A-F]{24}) /\* Products \*/;'),
  );
  if ([runnerTarget, runnerConfigList, project, mainGroup, productsGroup]
      .contains(null)) {
    return false;
  }

  // Runner's configurations: name -> base .xcconfig reference (if any).
  final runnerConfigIds = RegExp(r'\t\t\t\t([0-9A-F]{24}) /\* ([^*]+) \*/,')
      .allMatches(_block(content, '$runnerConfigList /* Build configuration list')!)
      .map((m) => (id: m[1]!, name: m[2]!))
      .toList();

  final used = RegExp(r'\b[0-9A-F]{24}\b').allMatches(content).map((m) => m[0]!).toSet();
  var counter = 0;
  String id() {
    while (true) {
      final candidate = 'B0BB1E${(counter++).toRadixString(16).toUpperCase().padLeft(18, '0')}';
      if (used.add(candidate)) return candidate;
    }
  }

  final target = id();
  final product = id();
  final group = id();
  final source = id();
  final sourceBuildFile = id();
  final sourcesPhase = id();
  final frameworksPhase = id();
  final resourcesPhase = id();
  final buildScript = id();
  final embedScript = id();
  final proxy = id();
  final dependency = id();
  final configList = id();

  // Swift Package Manager: link the generated plugin package like Runner.
  final spmPackage = RegExp(
    r'\t\t([0-9A-F]{24}) /\* XCLocalSwiftPackageReference "Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage" \*/ = \{',
  ).firstMatch(content)?.group(1);
  final spmProduct = spmPackage == null ? null : id();
  final spmBuildFile = spmPackage == null ? null : id();

  final configs = <String, String>{};
  for (final config in runnerConfigIds) {
    final runnerBlock = _block(content, '${config.id} /* ${config.name} */')!;
    final base = RegExp(r'baseConfigurationReference = ([^;]+);')
        .firstMatch(runnerBlock)
        ?.group(1);
    final debug = config.name.startsWith('Debug');
    configs[id()] = '''
\t\t\tisa = XCBuildConfiguration;
${base == null ? '' : '\t\t\tbaseConfigurationReference = $base;\n'}\t\t\tbuildSettings = {
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tENABLE_USER_SCRIPT_SANDBOXING = NO;
\t\t\t\tGENERATE_INFOPLIST_FILE = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 15.0;
\t\t\t\tMARKETING_VERSION = 1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier.RunnerUITests;
\t\t\t\tPRODUCT_NAME = "\$(TARGET_NAME)";
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t\tTEST_TARGET_NAME = Runner;${debug ? '\n\t\t\t\tONLY_ACTIVE_ARCH = YES;' : ''}
\t\t\t};
\t\t\tname = ${config.name.contains('-') ? '"${config.name}"' : config.name};
\t\t};
|${config.name}''';
  }

  String insertInSection(String text, String section, String entries) {
    final end = '/* End $section section */';
    final at = text.indexOf(end);
    if (at >= 0) return text.replaceRange(at, at, entries);
    // Section missing: add it at the end of the objects.
    final objectsEnd = text.lastIndexOf('\t};\n\trootObject');
    return text.replaceRange(
      objectsEnd,
      objectsEnd,
      '\n/* Begin $section section */\n$entries$end\n',
    );
  }

  content = insertInSection(content, 'PBXBuildFile',
      '\t\t$sourceBuildFile /* RunnerUITests.m in Sources */ = {isa = PBXBuildFile; fileRef = $source /* RunnerUITests.m */; };\n'
      '${spmPackage == null ? '' : '\t\t$spmBuildFile /* FlutterGeneratedPluginSwiftPackage in Frameworks */ = {isa = PBXBuildFile; productRef = $spmProduct /* FlutterGeneratedPluginSwiftPackage */; };\n'}');
  content = insertInSection(content, 'PBXContainerItemProxy', '''
\t\t$proxy /* PBXContainerItemProxy */ = {
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = $project /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = $runnerTarget;
\t\t\tremoteInfo = Runner;
\t\t};
''');
  content = insertInSection(content, 'PBXFileReference',
      '\t\t$product /* RunnerUITests.xctest */ = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = RunnerUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; };\n'
      '\t\t$source /* RunnerUITests.m */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = RunnerUITests.m; sourceTree = "<group>"; };\n');
  content = insertInSection(content, 'PBXFrameworksBuildPhase', '''
\t\t$frameworksPhase /* Frameworks */ = {
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
${spmPackage == null ? '' : '\t\t\t\t$spmBuildFile /* FlutterGeneratedPluginSwiftPackage in Frameworks */,\n'}\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
''');
  content = insertInSection(content, 'PBXGroup', '''
\t\t$group /* RunnerUITests */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t$source /* RunnerUITests.m */,
\t\t\t);
\t\t\tpath = RunnerUITests;
\t\t\tsourceTree = "<group>";
\t\t};
''');
  content = _appendToList(content, '$mainGroup = {', 'children', '$group /* RunnerUITests */');
  content = _appendToList(content, '$productsGroup /* Products */ = {', 'children', '$product /* RunnerUITests.xctest */');

  content = insertInSection(content, 'PBXNativeTarget', '''
\t\t$target /* RunnerUITests */ = {
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = $configList /* Build configuration list for PBXNativeTarget "RunnerUITests" */;
\t\t\tbuildPhases = (
\t\t\t\t$buildScript /* xcode_backend build */,
\t\t\t\t$sourcesPhase /* Sources */,
\t\t\t\t$frameworksPhase /* Frameworks */,
\t\t\t\t$resourcesPhase /* Resources */,
\t\t\t\t$embedScript /* xcode_backend embed_and_thin */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t$dependency /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = RunnerUITests;
${spmPackage == null ? '' : '\t\t\tpackageProductDependencies = (\n\t\t\t\t$spmProduct /* FlutterGeneratedPluginSwiftPackage */,\n\t\t\t);\n'}\t\t\tproductName = RunnerUITests;
\t\t\tproductReference = $product /* RunnerUITests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.ui-testing";
\t\t};
''');
  content = _appendToList(content, '$project /* Project object */ = {', 'targets', '$target /* RunnerUITests */');
  content = content.replaceFirst(
    RegExp(r'(\t\t\t\tTargetAttributes = \{\n)'),
    '\t\t\t\tTargetAttributes = {\n'
        '\t\t\t\t\t$target = {\n'
        '\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;\n'
        '\t\t\t\t\t\tTestTargetID = $runnerTarget;\n'
        '\t\t\t\t\t};\n',
  );

  content = insertInSection(content, 'PBXResourcesBuildPhase', '''
\t\t$resourcesPhase /* Resources */ = {
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
''');
  String script(String phaseId, String name, String action) => '''
\t\t$phaseId /* $name */ = {
\t\t\tisa = PBXShellScriptBuildPhase;
\t\t\talwaysOutOfDate = 1;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\tinputPaths = (
\t\t\t);
\t\t\tname = "$name";
\t\t\toutputPaths = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t\tshellPath = /bin/sh;
\t\t\tshellScript = "/bin/sh \\"\$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh\\" $action\\n";
\t\t};
''';
  content = insertInSection(content, 'PBXShellScriptBuildPhase',
      script(buildScript, 'xcode_backend build', 'build') +
          script(embedScript, 'xcode_backend embed_and_thin', 'embed_and_thin'));
  content = insertInSection(content, 'PBXSourcesBuildPhase', '''
\t\t$sourcesPhase /* Sources */ = {
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t$sourceBuildFile /* RunnerUITests.m in Sources */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t};
''');
  content = insertInSection(content, 'PBXTargetDependency', '''
\t\t$dependency /* PBXTargetDependency */ = {
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = $runnerTarget /* Runner */;
\t\t\ttargetProxy = $proxy /* PBXContainerItemProxy */;
\t\t};
''');

  final configEntries = StringBuffer();
  final listEntries = StringBuffer();
  for (final entry in configs.entries) {
    final parts = entry.value.split('|');
    final name = parts.last;
    configEntries.write('\t\t${entry.key} /* $name */ = {\n${parts.first}\n');
    listEntries.write('\t\t\t\t${entry.key} /* $name */,\n');
  }
  content = insertInSection(content, 'XCBuildConfiguration', configEntries.toString());
  content = insertInSection(content, 'XCConfigurationList', '''
\t\t$configList /* Build configuration list for PBXNativeTarget "RunnerUITests" */ = {
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
$listEntries\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t};
''');
  if (spmPackage != null) {
    content = insertInSection(content, 'XCSwiftPackageProductDependency', '''
\t\t$spmProduct /* FlutterGeneratedPluginSwiftPackage */ = {
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tproductName = FlutterGeneratedPluginSwiftPackage;
\t\t};
''');
  }
  pbxproj.writeAsStringSync(content);

  _addToSchemes(projectName, target);
  _addToPodfile(projectName);
  return true;
}

/// Every scheme tests RunnerUITests; Patrol doesn't support parallel runs.
void _addToSchemes(String projectName, String target) {
  final dir = Directory('$projectName/ios/Runner.xcodeproj/xcshareddata/xcschemes');
  if (!dir.existsSync()) return;
  for (final scheme in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.xcscheme'))) {
    var content = scheme.readAsStringSync();
    if (content.contains('RunnerUITests')) continue;
    final testable = '''
         <TestableReference
            skipped = "NO"
            parallelizable = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "$target"
               BuildableName = "RunnerUITests.xctest"
               BlueprintName = "RunnerUITests"
               ReferencedContainer = "container:Runner.xcodeproj">
            </BuildableReference>
         </TestableReference>
''';
    if (content.contains('</Testables>')) {
      content = content.replaceFirst('      </Testables>', '$testable      </Testables>');
    } else {
      content = content.replaceFirstMapped(
        RegExp(r'(<TestAction[^>]*>)'),
        (m) => '${m[1]}\n      <Testables>\n$testable      </Testables>',
      );
    }
    scheme.writeAsStringSync(content);
  }
}

/// CocoaPods: RunnerUITests gets Runner's pods (patrol among them).
void _addToPodfile(String projectName) {
  final podfile = File('$projectName/ios/Podfile');
  if (!podfile.existsSync()) return;
  final content = podfile.readAsStringSync();
  if (content.contains("target 'RunnerUITests'")) return;
  podfile.writeAsStringSync(content.replaceFirstMapped(
    RegExp(r"(  target 'RunnerTests' do\n    inherit! :search_paths\n  end\n)"),
    (m) => "${m[1]}  target 'RunnerUITests' do\n    inherit! :complete\n  end\n",
  ));
}

String? _match(String content, RegExp pattern) => pattern.firstMatch(content)?.group(1);

/// The text of the object whose header starts with [header], up to `};`.
String? _block(String content, String header) {
  final start = content.indexOf('\t\t$header');
  if (start < 0) return null;
  final end = content.indexOf('\n\t\t};\n', start);
  return content.substring(start, end);
}

/// Adds [entry] to the `list = ( ... );` inside the object starting with
/// [objectHeader].
String _appendToList(String content, String objectHeader, String list, String entry) {
  final start = content.indexOf('\t\t$objectHeader');
  if (start < 0) return content;
  final listStart = content.indexOf('\t\t\t$list = (\n', start);
  final listEnd = content.indexOf('\t\t\t);\n', listStart);
  return content.replaceRange(listEnd, listEnd, '\t\t\t\t$entry,\n');
}
