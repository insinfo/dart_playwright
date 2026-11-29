import 'dart:typed_data';

import 'package:playwright_core/src/server/evaluation_serializer.dart';
import 'package:test/test.dart';

void main() {
  group('serializeArgument', () {
    test('primitives travel as themselves', () {
      expect(serializeArgument(1), 1);
      expect(serializeArgument(1.5), 1.5);
      expect(serializeArgument('a'), 'a');
      expect(serializeArgument(true), true);
    });

    test('null, undefined and the special doubles', () {
      expect(serializeArgument(null), {'v': 'null'});
      expect(serializeArgument(undefined), {'v': 'undefined'});
      expect(serializeArgument(double.nan), {'v': 'NaN'});
      expect(serializeArgument(double.infinity), {'v': 'Infinity'});
      expect(serializeArgument(double.negativeInfinity), {'v': '-Infinity'});
      expect(serializeArgument(-0.0), {'v': '-0'});
      expect(serializeArgument(0.0), 0.0);
    });

    test('dates, urls, regexps, bigints and errors', () {
      expect(serializeArgument(DateTime.utc(2020, 5, 27, 1, 31, 38, 506, 9)),
          {'d': '2020-05-27T01:31:38.506Z'});
      expect(serializeArgument(Uri.parse('https://example.com/a')),
          {'u': 'https://example.com/a'});
      expect(
          serializeArgument(
              RegExp('a.b', caseSensitive: false, multiLine: true)),
          {
            'r': {'p': 'a.b', 'f': 'im'}
          });
      expect(serializeArgument(BigInt.parse('123456789012345678901234567890')),
          {'bi': '123456789012345678901234567890'});
      expect(serializeArgument(const EvaluatedJsError('E', 'm', 's')), {
        'e': {'n': 'E', 'm': 'm', 's': 's'}
      });
    });

    test('typed data and buffers', () {
      expect(serializeArgument(Uint8List.fromList([1, 2, 3])), {
        'ta': {'b': 'AQID', 'k': 'ui8'}
      });
      expect(serializeArgument(Uint8ClampedList.fromList([1])), {
        'ta': {'b': 'AQ==', 'k': 'ui8c'}
      });
      // A view serializes its own bytes, not the whole buffer.
      final view = Uint8List.fromList([9, 1, 2, 9]).buffer.asUint8List(1, 2);
      expect(serializeArgument(view), {
        'ta': {'b': 'AQI=', 'k': 'ui8'}
      });
      expect(serializeArgument(Uint8List.fromList([1, 2, 3]).buffer), {
        'ab': {'b': 'AQID'}
      });
    });

    test('lists and maps keep shared and cyclic references', () {
      final shared = {'x': 1};
      expect(
          serializeArgument({
            'a': shared,
            'b': [shared]
          }),
          {
            'o': [
              {
                'k': 'a',
                'v': {
                  'o': [
                    {'k': 'x', 'v': 1}
                  ],
                  'id': 2
                }
              },
              {
                'k': 'b',
                'v': {
                  'a': [
                    {'ref': 2}
                  ],
                  'id': 3
                }
              },
            ],
            'id': 1
          });
      final cyclic = <String, Object?>{};
      cyclic['self'] = cyclic;
      expect(serializeArgument(cyclic), {
        'o': [
          {
            'k': 'self',
            'v': {'ref': 1}
          }
        ],
        'id': 1
      });
    });

    test('maps with other keys and sets are objects without properties', () {
      expect(serializeArgument({1: 2}), {'o': <Object>[], 'id': 1});
      expect(serializeArgument({1, 2}), {'o': <Object>[], 'id': 1});
    });

    test('the handle serializer is asked first', () {
      final handle = Object();
      expect(
          serializeArgument([handle],
              handleSerializer: (value) =>
                  identical(value, handle) ? {'h': 0} : null),
          {
            'a': [
              {'h': 0}
            ],
            'id': 1
          });
    });

    test('an unexpected value names its position', () {
      void fn() {}
      expect(
          () => serializeArgument({
                'a': {
                  'inner': ['x', fn]
                }
              }),
          throwsA(predicate((e) => '$e'
              .contains('Attempting to serialize unexpected value at position '
                  '"a.inner[1]"'))));
      expect(
          () => serializeArgument(fn),
          throwsA(predicate((e) =>
              '$e'.contains('Attempting to serialize unexpected value: '))));
    });
  });

  group('parseEvaluationResult', () {
    test('reads what the page serializer writes', () {
      expect(parseEvaluationResult({'v': 'undefined'}), isNull);
      expect((parseEvaluationResult({'v': 'NaN'}) as double).isNaN, true);
      final negativeZero = parseEvaluationResult({'v': '-0'}) as double;
      expect(negativeZero == 0 && negativeZero.isNegative, true);
      expect(parseEvaluationResult({'d': '2020-05-27T01:31:38.506Z'}),
          DateTime.utc(2020, 5, 27, 1, 31, 38, 506));
      final cyclic = parseEvaluationResult({
        'o': [
          {
            'k': 'b',
            'v': {'ref': 1}
          }
        ],
        'id': 1
      }) as Map;
      expect(identical(cyclic['b'], cyclic), true);
    });
  });
}
