# 0.2.0

- Native folders come from the chosen Flutter SDK's `flutter create` (Flutter 3.32 to 3.50).
- New variables: `api_client`, `flutter_version`, `flutter_command`, `flavors`, `routing`, `tests`, `e2e_framework`.
- Network layer for Dio, HTTP, Retrofit, Chopper and GraphQL, registered in dependency injection.
- Build flavors for Android, iOS and Dart.
- Routing with Navigator, go_router, auto_route or GetX, and a feature menu on the home screen.
- Generated unit, widget, golden (Alchemist) and end-to-end (integration_test or Patrol) tests.
- Bunny lint preset and architecture rules (test plus analyzer plugin on Flutter 3.38+).
- material_ui on Flutter 3.47+ (except GetX apps).
- Fixes for GetX, MobX and Redux with the Theme Manager and Localization modules, and for push notifications without Firebase config.

# 0.1.0+1

- Initial release.
