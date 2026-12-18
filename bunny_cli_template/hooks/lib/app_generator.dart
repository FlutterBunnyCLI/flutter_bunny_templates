import 'dart:io';

import 'package:mason/mason.dart';

/// Generates the App widget and required files
void generateAppWidget(
    HookContext context,
    String projectName,
    String architecture,
    String stateManagement,
    List<dynamic> features,
    List<dynamic> modules) {
  context.logger.info('Generating App widget for $projectName');

  // Create app directory if it doesn't exist
  final appDirectory = Directory('$projectName/lib/app');
  if (!appDirectory.existsSync()) {
    appDirectory.createSync(recursive: true);
    context.logger.info('Created directory: lib/app');
  }

  // Generate app.dart file
  _generateAppDartFile(
      context, projectName, architecture, stateManagement, features, modules);

  // Generate app_router.dart if needed
  if (modules.contains('Routing')) {
    _generateAppRouterFile(context, projectName, features, architecture);
  }

  context.logger.success('App widget generated successfully!');
}

/// Generate the main app.dart file
void _generateAppDartFile(
    HookContext context,
    String projectName,
    String architecture,
    String stateManagement,
    List<dynamic> features,
    List<dynamic> modules) {
  final filePath = '$projectName/lib/app/app.dart';

  // For GetX architecture, just call the improved GetX generator
  if (stateManagement == 'GetX') {
    final content = _generateGetXAppClass(projectName, modules);
    final file = File(filePath);
    file.writeAsStringSync(content);
    context.logger.info('Created file: $filePath');
    return;
  }

  // The rest of the original function for other state management options
  // Determine imports based on modules and features
  final themeImport = modules.contains('Theme Manager')
      ? "import 'package:$projectName/core/design_system/theme_extension/app_theme_extension.dart';\n" +
          "import 'package:$projectName/core/design_system/theme_extension/theme_manager.dart';\n"
      : '';

  final localizationImport = modules.contains('Localization')
      ? "import 'package:$projectName/core/localization/localization.dart';\n" +
          "import 'package:flutter_localizations/flutter_localizations.dart';\n" +
          "import 'package:$projectName/core/localization/generated/app_localizations.dart';\n"
      : '';

  final pushNotificationImport = modules.contains('Push Notification')
      ? "import 'package:$projectName/core/notifications/notification_handler.dart';\n"
      : '';

  // Import specific state management libraries
  String stateManagementImport = '';
  switch (stateManagement) {
    case 'Bloc':
      stateManagementImport =
          "import 'package:flutter_bloc/flutter_bloc.dart';\n";
      if (modules.contains('Localization')) {
        stateManagementImport +=
            "import 'package:$projectName/core/localization/bloc/locale_bloc.dart';\n";
      }
      break;
    case 'Provider':
      stateManagementImport = "import 'package:provider/provider.dart';\n";
      if (modules.contains('Localization')) {
        stateManagementImport +=
            "import 'package:$projectName/core/localization/providers/localization_provider.dart';\n";
      }
      break;
    case 'Riverpod':
      stateManagementImport = "import 'package:flutter_riverpod/flutter_riverpod.dart';\n";
      if (modules.contains('Localization')) {
        stateManagementImport += "import 'package:$projectName/core/localization/providers/locale_provider.dart';\n";
      }
      break;
    // GetX is handled separately above
    case 'MobX':
      stateManagementImport =
          "import 'package:flutter_mobx/flutter_mobx.dart';\nimport 'package:mobx/mobx.dart';\n";
      if (modules.contains('Localization')) {
        stateManagementImport +=
            "import 'package:$projectName/core/localization/stores/localization_store.dart';\n";
      }
      break;
    case 'Redux':
      stateManagementImport =
          "import 'package:flutter_redux/flutter_redux.dart';\nimport 'package:redux/redux.dart';\n"
          "import 'package:$projectName/core/redux/app_state.dart';\n";
      break;
  }

  // Always import the FlutterBunnyScreen
  final bunnyScreenImport =
      "import 'package:$projectName/app/app_flutter_bunny.dart';\n";

  // Generate App class based on state management
  String appClass = '';
  String appInitInMain = ''; // For initialization needed in main.dart

  switch (stateManagement) {
    case 'Bloc':
      appClass = _generateBlocAppClass(projectName, modules);
      break;
    case 'Provider':
      appClass = _generateProviderAppClass(projectName, modules);
      break;
    case 'Riverpod':
      appClass = _generateRiverpodAppClass(projectName, modules);
      break;
    // GetX is handled separately above
    case 'MobX':
      appClass = _generateMobXAppClass(projectName, modules);
      break;
    case 'Redux':
      appClass = _generateReduxAppClass(projectName, modules);
      break;
    default:
      appClass = _generateDefaultAppClass(projectName, modules);
      break;
  }

  final content = '''
import 'package:flutter/material.dart';
$stateManagementImport
$themeImport
$localizationImport
$pushNotificationImport
$bunnyScreenImport

$appClass

$appInitInMain
''';

  final file = File(filePath);
  file.writeAsStringSync(content);
  context.logger.info('Created file: $filePath');
}

/// Generate BLoC implementation of App
String _generateBlocAppClass(String projectName, List<dynamic> modules) {
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');
  final hasPushNotification = modules.contains('Push Notification');

  final blocProviders = [
    hasTheme ? 'BlocProvider(create: (_) => ThemeCubit()),' : '',
    hasLocalization ? 'BlocProvider(create: (_) => LocaleBloc()),' : '',
  ].where((provider) => provider.isNotEmpty).join('\n        ');

  final themeConfig = hasTheme
      ? '''
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: context.watch<ThemeCubit>().state.themeMode.toThemeMode(),'''
      : '''
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),''';

  final localizationConfig = hasLocalization
      ? '''
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      locale: context.watch<LocaleBloc>().state.locale,'''
      : '';

  return '''
/// Main App widget that configures the application using BLoC pattern.
class App extends StatelessWidget {
  /// Creates a new App instance.
  const App({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        $blocProviders
      ],
      child: Builder(
        builder: (context) {
          return MaterialApp(
            title: '$projectName',
            debugShowCheckedModeBanner: false,
$themeConfig
$localizationConfig
            home: const FlutterBunnyScreen(),
          );
        },
      ),
    );
  }
}
''';
}

/// Generate Provider implementation of App
String _generateProviderAppClass(String projectName, List<dynamic> modules) {
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');
  final hasPushNotification = modules.contains('Push Notification');

  final providers = [
    hasTheme ? 'ChangeNotifierProvider(create: (_) => ThemeProvider()),' : '',
    hasLocalization
        ? 'ChangeNotifierProvider(create: (_) => LocalizationProvider()),'
        : '',
  ].where((provider) => provider.isNotEmpty).join('\n        ');

  final themeConfig = hasTheme
      ? '''
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: Provider.of<ThemeProvider>(context).themeMode.toThemeMode(),'''
      : '''
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),''';

  final localizationConfig = hasLocalization
      ? '''
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      locale: Provider.of<LocalizationProvider>(context).locale,'''
      : '';

  return '''
/// Main App widget that configures the application using Provider pattern.
class App extends StatelessWidget {
  /// Creates a new App instance.
  const App({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        $providers
      ],
      child: Builder(
        builder: (context) {
          return MaterialApp(
            title: '$projectName',
            debugShowCheckedModeBanner: false,
$themeConfig
$localizationConfig
            home: const FlutterBunnyScreen(),
          );
        },
      ),
    );
  }
}
''';
}

/// Generate Riverpod implementation of App
String _generateRiverpodAppClass(String projectName, List<dynamic> modules) {
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');
  final hasPushNotification = modules.contains('Push Notification');

  final themeConfig = hasTheme
      ? '''
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ref.watch(flutterThemeModeProvider),'''
      : '''
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),''';

  final localizationConfig = hasLocalization
      ? '''
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      locale: ref.watch(localeProvider),'''
      : '';

  return '''
/// Main App widget that configures the application using Riverpod.
class App extends StatelessWidget {
  /// Creates a new App instance.
  const App({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      child: Consumer(
        builder: (context, ref, _) {
          return MaterialApp(
            title: '$projectName',
            debugShowCheckedModeBanner: false,
$themeConfig
$localizationConfig
            home: const FlutterBunnyScreen(),
          );
        },
      ),
    );
  }
}
''';
}

/// Generate GetX implementation of App
/// Generate GetX implementation of App
String _generateGetXAppClass(String projectName, List<dynamic> modules) {
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');
  final hasPushNotification = modules.contains('Push Notification');

  // Correct imports for GetX
  final themeImport = hasTheme
      ? "import 'package:$projectName/core/design_system/theme_extension/app_theme_extension.dart';\n" +
          "import 'package:$projectName/core/design_system/theme_extension/theme_manager.dart';\n"
      : '';

  final localizationImport = hasLocalization
      ? "import 'package:$projectName/core/localization/controllers/localization_controller.dart';\n" +
          "import 'package:$projectName/core/localization/generated/app_localizations.dart';\n"
      : '';

  final pushNotificationImport = hasPushNotification
      ? "import 'package:$projectName/core/notifications/notification_handler.dart';\n"
      : '';

  final themeConfig = hasTheme
      ? '''
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: Get.find<ThemeController>().themeMode,'''
      : '''
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),''';

  final localizationConfig = hasLocalization
      ? '''
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      locale: Get.find<LocalizationController>().locale,
      '''
      : '';

  final initializeControllers = '''
// Main app initialization block for main.dart
/// Initialize GetX controllers before running the app
void initializeControllers() {
  ${hasTheme ? "// Register theme controller\n  if (!Get.isRegistered<ThemeController>()) {\n    Get.put(ThemeController());\n  }\n" : ""}  
  ${hasLocalization ? "// Register localization controller\n  if (!Get.isRegistered<LocalizationController>()) {\n    Get.put(LocalizationController());\n  }\n" : ""}
}
''';

  return '''
import 'package:flutter/material.dart';
import 'package:get/get.dart';
$themeImport$localizationImport$pushNotificationImport
import 'package:$projectName/app/app_flutter_bunny.dart';

/// Main App widget that configures the application using GetX.
class App extends StatelessWidget {
  /// Creates a new App instance.
  const App({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: '$projectName',
      debugShowCheckedModeBanner: false,
$themeConfig
$localizationConfig
      home: const FlutterBunnyScreen(),
    );
  }
}

$initializeControllers
''';
}

/// Generate MobX implementation of App
String _generateMobXAppClass(String projectName, List<dynamic> modules) {
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');
  final hasPushNotification = modules.contains('Push Notification');

  final themeConfig = hasTheme
      ? '''
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeStore.flutterThemeMode,'''
      : '''
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),''';

  final localizationConfig = hasLocalization
      ? '''
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      locale: localizationStore.locale,'''
      : '';

  return '''
/// Main App widget that configures the application using MobX.
class App extends StatelessWidget {
  /// Creates a new App instance.
  const App({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) {
        return MaterialApp(
          title: '$projectName',
          debugShowCheckedModeBanner: false,
$themeConfig
$localizationConfig
          home: const FlutterBunnyScreen(),
        );
      },
    );
  }
}
''';
}

/// Generate Redux implementation of App
String _generateReduxAppClass(String projectName, List<dynamic> modules) {
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');

  // Innermost first: MaterialApp, wrapped by a StoreConnector per slice of
  // state it reads.
  var tree = '''MaterialApp(
          title: '$projectName',
          debugShowCheckedModeBanner: false,
          theme: ${hasTheme ? 'AppTheme.light' : 'ThemeData.light(useMaterial3: true)'},
          darkTheme: ${hasTheme ? 'AppTheme.dark' : 'ThemeData.dark(useMaterial3: true)'},${hasTheme ? '\n          themeMode: themeMode,' : ''}${hasLocalization ? '\n          supportedLocales: AppLocalizations.supportedLocales,\n          localizationsDelegates: AppLocalizations.localizationsDelegates,\n          locale: locale,' : ''}
          home: const FlutterBunnyScreen(),
        )''';
  if (hasLocalization) {
    tree = '''StoreConnector<AppState, Locale>(
        converter: (store) => store.state.localeState.locale,
        builder: (context, locale) => $tree,
      )''';
  }
  if (hasTheme) {
    tree = '''StoreConnector<AppState, ThemeMode>(
        converter: (store) => store.state.themeState.flutterThemeMode,
        builder: (context, themeMode) => $tree,
      )''';
  }

  return '''
/// Main App widget that configures the application using Redux.
class App extends StatelessWidget {
  final Store<AppState> store;

  /// Creates a new App instance with the Redux store.
  const App({Key? key, required this.store}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return StoreProvider<AppState>(
      store: store,
      child: $tree,
    );
  }
}
''';
}

/// Generate default implementation of App with internal state management
String _generateDefaultAppClass(String projectName, List<dynamic> modules) {
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');
  final hasPushNotification = modules.contains('Push Notification');

  String themeInit = hasTheme
      ? '''
  ThemeMode _themeMode = ThemeMode.system;
  
  @override
  void initState() {
    super.initState();
    _initializeTheme();
    ${hasLocalization ? '_initializeLocale();' : ''}
  }
  
  Future<void> _initializeTheme() async {
    await themeManager.initialize();
    setState(() {
      _themeMode = themeManager.themeMode;
    });
    
    // Listen for theme changes
    themeManager.addListener(_onThemeChanged);
  }
  
  void _onThemeChanged(ThemeModeEnum theme) {
    setState(() {
      _themeMode = theme.toThemeMode();
    });
  }
  
  @override
  void dispose() {
    themeManager.removeListener(_onThemeChanged);
    super.dispose();
  }'''
      : '';

  String localeInit = hasLocalization
      ? '''
  Locale _locale = const Locale('en');

  ${!hasTheme ? '@override\n  void initState() {\n    super.initState();\n    _initializeLocale();\n  }\n' : ''}
  
  Future<void> _initializeLocale() async {
    // Implementation depends on how locale is stored
    if (localeManager != null) {
      setState(() {
        _locale = localeManager.locale;
      });
      
      localeManager.addListener((locale) {
        setState(() {
          _locale = locale;
        });
      });
    }
  }'''
      : '';

  final themeConfig = hasTheme
      ? '''
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _themeMode,'''
      : '''
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),''';

  final localizationConfig = hasLocalization
      ? '''
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      locale: _locale,'''
      : '';

  return '''
/// Main App widget that configures the application with internal state management.
class App extends StatefulWidget {
  /// Creates a new App instance.
  const App({Key? key}) : super(key: key);

  @override
  _AppState createState() => _AppState();
}

class _AppState extends State<App> {
$themeInit
$localeInit

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '$projectName',
      debugShowCheckedModeBanner: false,
$themeConfig
$localizationConfig
      home: const FlutterBunnyScreen(),
    );
  }
}
''';
}

/// Generate app_router.dart file for routing
void _generateAppRouterFile(HookContext context, String projectName,
    List<dynamic> features, String architecture) {
  final filePath = '$projectName/lib/app/app_router.dart';

  // this import changes based on the architecture you choose

  // Generate imports for feature pages
  final importStatements = features.map((feature) {
    final featureName = feature.toString().toLowerCase().replaceAll(' ', '_');
    return "import 'package:$projectName/features/$featureName/presentation/pages/${featureName}_page.dart';";
  }).join('\n');

  // Generate route cases for features
  final routeCases = features.map((feature) {
    final featureName = feature.toString().toLowerCase().replaceAll(' ', '_');
    final className = toClassName(featureName);
    return '''
      case '/$featureName':
        return MaterialPageRoute(builder: (_) => const ${className}Page());''';
  }).join('\n');

  final content = '''
import 'package:flutter/material.dart';
$importStatements

/// Handles application routing
class AppRouter {
  /// Generates routes based on route name
  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    switch (settings.name) {
      case '/':
        // Determine the home route based on features
        ${features.contains('Authentication') ? "return MaterialPageRoute(builder: (_) => const AuthenticationPage());" : features.contains('Dashboard') ? "return MaterialPageRoute(builder: (_) => const DashboardPage());" : features.contains('Home') ? "return MaterialPageRoute(builder: (_) => const HomePage());" : "return MaterialPageRoute(builder: (_) => const Scaffold(body: Center(child: Text('Welcome'))));"}
$routeCases
      default:
        return MaterialPageRoute(
          builder: (_) => Scaffold(
            body: Center(
              child: Text('No route defined for \${settings.name}'),
            ),
          ),
        );
    }
  }
}
''';

  final file = File(filePath);
  file.writeAsStringSync(content);
  context.logger.info('Created file: $filePath');
}

/// Helper function to convert string to class name (PascalCase)
String toClassName(String name) {
  final parts = name.split('_');
  return parts
      .map((part) =>
          part.isNotEmpty ? part[0].toUpperCase() + part.substring(1) : '')
      .join('');
}
