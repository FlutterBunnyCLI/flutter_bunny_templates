import 'dart:io';

import 'package:flutter_bunny_cli/flutter_release.dart';
import 'package:flutter_bunny_cli/routing_generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('RoutingKind.parse', () {
    test('accepts names and labels', () {
      expect(RoutingKind.parse('go_router', stateManagement: 'Bloc'),
          RoutingKind.goRouter);
      expect(RoutingKind.parse('auto_route', stateManagement: 'Bloc'),
          RoutingKind.autoRoute);
      expect(RoutingKind.parse('Navigator', stateManagement: 'Bloc'),
          RoutingKind.navigator);
    });

    test('defaults to Navigator, and GetX routing only for GetX apps', () {
      expect(RoutingKind.parse(null, stateManagement: 'Riverpod'),
          RoutingKind.navigator);
      expect(RoutingKind.parse('GetX', stateManagement: 'Riverpod'),
          RoutingKind.navigator);
      expect(RoutingKind.parse(null, stateManagement: 'GetX'), RoutingKind.getx);
      expect(RoutingKind.parse('go_router', stateManagement: 'GetX'),
          RoutingKind.getx);
      expect(RoutingKind.parse('Navigator', stateManagement: 'GetX'),
          RoutingKind.navigator);
    });
  });

  group('generateRouting', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('bunny_routing_');
      void write(String path, String content) => File(p.join(root.path, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
      write('app/pubspec.yaml',
          'name: app\n\ndependencies:\n  flutter:\n    sdk: flutter\n\ndev_dependencies:\n  build_runner: ^2.4.6\n');
      write('app/lib/app/app.dart', '''
import 'package:flutter/material.dart';
import 'package:app/app/app_flutter_bunny.dart';

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        home: const FlutterBunnyScreen(),
      );
}
''');
      write('app/lib/app/app_flutter_bunny.dart', '''
import 'package:flutter/material.dart';

class FlutterBunnyScreen extends StatefulWidget {
  const FlutterBunnyScreen({super.key});
}

Widget build() => Scaffold(
      body: SingleChildScrollView(
        child: Column(
          children: [
            Text('Theme'),
          ],
        ),
      ),
    );
''');
      write('app/lib/features/user_profile/presentation/pages/user_profile_page.dart', '''
import 'package:flutter/material.dart';

class UserProfilePage extends StatelessWidget {
  const UserProfilePage({super.key});
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text('User Profile')));
}
''');
    });
    tearDown(() => root.deleteSync(recursive: true));

    String read(String path) => File(p.join(root.path, path)).readAsStringSync();

    void generate(String routing, {String state = 'Bloc', String flutter = '3.50'}) {
      inDirectory(root, () {
        generateRouting(
          fakeContext({'routing': routing}),
          projectName: 'app',
          stateManagement: state,
          release: FlutterRelease.find(flutter)!,
        );
      });
    }

    test('route constants, menu and home screen for every router', () {
      generate('Navigator');
      final constants = read('app/lib/core/routes/route_constants.dart');
      expect(constants, contains("static const String home = '/';"));
      expect(constants, contains("static const String userProfile = '/user-profile';"));
      expect(constants, contains("(userProfile, 'User Profile'),"));
      final home = read('app/lib/app/app_flutter_bunny.dart');
      expect(home, contains('const FeatureMenu(),'));
      expect(home, contains("import 'package:app/app/feature_menu.dart';"));
    });

    test('Navigator: onGenerateRoute in MaterialApp', () {
      generate('Navigator');
      expect(read('app/lib/core/routes/app_router.dart'),
          contains('RouteConstants.userProfile => const UserProfilePage(),'));
      final app = read('app/lib/app/app.dart');
      expect(app, contains('onGenerateRoute: AppRouter.onGenerateRoute,'));
      expect(app, isNot(contains('home:')));
      expect(read('app/lib/core/routes/app_navigator.dart'),
          contains('Navigator.of(context).pushNamed(path)'));
    });

    test('go_router: MaterialApp.router and a version-safe dependency', () {
      generate('go_router');
      expect(read('app/lib/app/app.dart'), contains('MaterialApp.router('));
      expect(read('app/lib/app/app.dart'), contains('routerConfig: appRouter,'));
      expect(read('app/pubspec.yaml'), contains('  go_router: ^18.0.0'));
    });

    test('go_router before Flutter 3.47 stays below 18 (material_ui)', () {
      generate('go_router', flutter: '3.44');
      expect(read('app/pubspec.yaml'), contains("  go_router: '>=14.0.0 <18.0.0'"));
    });

    test('auto_route: @RoutePage names and the generator', () {
      generate('auto_route');
      expect(read('app/lib/features/user_profile/presentation/pages/user_profile_page.dart'),
          contains("@RoutePage(name: 'UserProfileRoute')\nclass UserProfilePage "));
      expect(read('app/lib/app/app_flutter_bunny.dart'),
          contains("@RoutePage(name: 'FlutterBunnyRoute')\nclass FlutterBunnyScreen "));
      expect(read('app/lib/core/routes/app_router.dart'),
          contains('page: UserProfileRoute.page,'));
      expect(read('app/lib/app/app.dart'), contains('routerConfig: appRouter.config(),'));
      final pubspec = read('app/pubspec.yaml');
      expect(pubspec, contains('  auto_route: ^11.2.0'));
      expect(pubspec, contains("  auto_route_generator: '>=10.0.0 <11.0.0'"));
    });

    test('auto_route versions follow the Flutter APIs they need', () {
      generate('auto_route', flutter: '3.32');
      expect(read('app/pubspec.yaml'), contains("  auto_route: '>=10.0.0 <10.2.0'"));
    });

    test('GetX: getPages in GetMaterialApp', () {
      File(p.join(root.path, 'app/lib/app/app.dart')).writeAsStringSync(
          read('app/lib/app/app.dart').replaceAll('MaterialApp(', 'GetMaterialApp('));
      generate('GetX', state: 'GetX');
      expect(read('app/lib/app/app.dart'), contains('getPages: AppPages.pages,'));
      expect(read('app/lib/core/routes/app_navigator.dart'),
          contains('Get.toNamed<void>(path)'));
    });
  });
}
