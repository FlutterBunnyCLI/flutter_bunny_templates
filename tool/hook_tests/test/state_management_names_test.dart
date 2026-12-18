import 'package:flutter_bunny_cli/utils.dart';
import 'package:test/test.dart';

void main() {
  group('canonicalStateManagement', () {
    test('maps older Bloc spellings to the brick value', () {
      for (final value in ['Bloc', 'BLoC', 'bloc', ' BLOC ']) {
        expect(canonicalStateManagement(value), 'Bloc', reason: value);
      }
    });

    test('keeps every brick value as it is', () {
      for (final value in [
        'Provider',
        'Riverpod',
        'Bloc',
        'GetX',
        'MobX',
        'Redux',
      ]) {
        expect(canonicalStateManagement(value), value);
      }
    });

    test('fixes the case of other values', () {
      expect(canonicalStateManagement('getx'), 'GetX');
      expect(canonicalStateManagement('mobx'), 'MobX');
    });

    test('returns unknown values unchanged', () {
      expect(canonicalStateManagement('Signals'), 'Signals');
    });
  });
}
