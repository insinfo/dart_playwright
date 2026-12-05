// Porte de tests/page/expect-builtins.spec.ts.
//
// O spec do upstream testa os matchers genericos do jest que o `expect` de
// @playwright/test reexporta. Em Dart esse papel e de package:test (que
// package:playwright_test reexporta): cada `expect(a).toX(b)` vira o
// `expect(a, matcher)` equivalente, e `expect(() => ...).toThrow()` vira
// `expect(() => ..., throwsA(isA<TestFailure>()))`.
//
// Equivalencias usadas: toBe -> `same` (identidade; `equals` para BigInt, que
// e valor em JS); toEqual/toStrictEqual -> `equals`; objectContaining ->
// `containsPair`; arrayContaining -> `containsAll`; stringContaining e
// toMatch(string) -> `contains`; stringMatching/toMatch(regex) -> `matches`;
// any(T) -> `isA<T>()`; anything -> `isNotNull`; closeTo/toBeCloseTo(n, p) ->
// `closeTo(n, 10^-p / 2)`; arrayOf -> `everyElement`; toBeInstanceOf ->
// `isA<T>()`; toThrow -> `throwsA`. toHaveProperty e toMatchObject viram
// composicoes de `containsPair`/`contains` (chave de mapa) e `having` (indice
// de lista, campo de objeto), uma por caso.
//
// Nenhum teste usa a pagina, entao o arquivo nao abre navegador: rodar os
// mesmos matchers tres vezes, uma por motor, nao testaria nada a mais.
//
// O que so existe em JS (undefined distinto de null, truthiness, primitivos
// que nao sao instancia da classe, Symbol, propriedade nao enumeravel,
// prototype, construtor passado como valor) fica com `skip: 'API: ...'`.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';

/// O `expect(() => ...).toThrow()` que envolve uma assertion.
void fails(void Function() body) => expect(body, throwsA(isA<TestFailure>()));

/// `containsPair`/`contains` so para mapas: um valor que nao e mapa nao
/// tem a chave, em vez de explodir dentro do `isNot`.
Matcher hasKey(Object? key, [Object? value = _absent]) => allOf(isA<Map>(),
    identical(value, _absent) ? contains(key) : containsPair(key, value));

/// O item [index] de uma lista.
Matcher at(int index, Object? value) => allOf(
    isA<List>(),
    predicate<List>((l) => l.length > index, 'has index $index'),
    isA<List>().having((l) => l[index], '[$index]', value));

const _absent = Object();

const undefinedSkip = 'API: Dart nao tem undefined distinto de null';

class TestClassA {
  final int a;
  final int b;
  TestClassA(this.a, this.b);
  @override
  bool operator ==(Object other) =>
      other is TestClassA && other.a == a && other.b == b;
  @override
  int get hashCode => Object.hash(a, b);
}

class TestClassB {
  final int a;
  final int b;
  TestClassB(this.a, this.b);
  @override
  bool operator ==(Object other) =>
      other is TestClassB && other.a == a && other.b == b;
  @override
  int get hashCode => Object.hash(a, b);
}

class A {}

class B {}

class C extends B {}

class E extends C {}

class CustomError implements Exception {
  final String message;
  final Object? cause;
  CustomError(this.message, {this.cause});
  @override
  String toString() => 'CustomError: $message';
}

class Err extends CustomError {
  Err(super.message);
}

class Err2 extends CustomError {
  Err2(super.message);
}

Matcher throwsWithMessage(Object? message) =>
    throwsA(isA<CustomError>().having((e) => e.message, 'message', message));

void main() {
  group('expect-builtins.spec.ts', () {
    group('.toBe()', () {
      test('does not throw', () {
        expect('a', isNot(same('b')));
        expect('a', same('a'));
        expect(1, isNot(same(2)));
        expect(1, same(1));
        // expect(null).not.toBe(undefined): Dart nao tem undefined.
        expect(null, same(null));
        expect(double.nan, same(double.nan));
        expect(BigInt.from(1), isNot(equals(BigInt.from(2))));
        expect(BigInt.from(1), isNot(equals(1)));
        expect(BigInt.from(1), equals(BigInt.from(1)));
      });

      final pairs = <(String, Object?, Object?)>[
        ('1 and 2', 1, 2),
        ('true and false', true, false),
        ('{} and {}', <String, Object?>{}, <String, Object?>{}),
        ('{"a":1} and {"a":1}', {'a': 1}, {'a': 1}),
        ('{"a":1} and {"a":5}', {'a': 1}, {'a': 5}),
        ('{"b":2} and {"b":2}', {'a': null, 'b': 2}, {'b': 2}),
        (
          '"2020-02-20T00:00:00.000Z" and "2020-02-20T00:00:00.000Z"',
          DateTime.utc(2020, 2, 20),
          DateTime.utc(2020, 2, 20)
        ),
        ('{} and {}', RegExp('received'), RegExp('expected')),
        ('["abc"] and ["cde"]', ['abc'], ['cde']),
        ('[] and []', <Object?>[], <Object?>[]),
        ('null and undefined', null, null),
        ('0 and 0', -0.0, 0.0),
      ];
      for (final (i, (name, a, b)) in pairs.indexed) {
        test('fails for: $name #$i', () {
          fails(() => expect(a, same(b)));
        }, skip: i == 10 ? undefinedSkip : null);
      }

      for (final (name, v) in <(String, Object?)>[
        ('false', false),
        ('1', 1),
        ('"a"', 'a'),
        ('undefined', null),
        ('null', null),
        ('{}', <String, Object?>{}),
        ('[]', <Object?>[]),
      ]) {
        test("fails for '$name' with '.not'", () {
          fails(() => expect(v, isNot(same(v))));
        }, skip: name == 'undefined' ? undefinedSkip : null);
      }

      test('does not crash on circular references', () {
        final obj = <String, Object?>{};
        obj['circular'] = obj;
        fails(() => expect(obj, same(<String, Object?>{})));
      });

      test(
          'matcherResult property contains matcher name, expected and actual values',
          () {
        final actual = {'a': 1};
        final expected = {'a': 2};
        // O `TestFailure` de package:test nao tem `matcherResult`: o nome do
        // matcher, o esperado e o recebido estao na mensagem.
        try {
          expect(actual, same(expected));
          fail('nao falhou');
        } on TestFailure catch (error) {
          expect(error.message, contains("same instance as {'a': 2}"));
          expect(error.message, contains("Actual: {'a': 1}"));
        }
      });
    });

    group('.toStrictEqual()', () {
      test('does not ignore keys with undefined values', () {
        expect({'a': null, 'b': 2}, isNot(equals({'b': 2})));
      });

      test('does not ignore keys with undefined values inside an array', () {
        expect([
          {'a': null}
        ], isNot(equals([<String, Object?>{}])));
      });

      test('passes when comparing same type', () {
        expect({'test': TestClassA(1, 2)}, equals({'test': TestClassA(1, 2)}));
      });

      test('does not pass for different types', () {
        expect({'test': TestClassA(1, 2)},
            isNot(equals({'test': TestClassB(1, 2)})));
      });

      test('passes for matching buffers', () {
        expect(Uint8List.fromList([1]), equals(Uint8List.fromList([1])));
        expect(Uint8List.fromList([]), equals(Uint8List.fromList([])));
        expect(Uint8List.fromList([9, 3]), equals(Uint8List.fromList([9, 3])));
      });

      test('does not pass when ArrayBuffers are not equal', () {
        expect(Uint8List.fromList([1, 2]),
            isNot(equals(Uint8List.fromList([0, 0]))));
      });
    });

    group('.toEqual()', () {
      final failing = <(Object?, Object?)>[
        (true, false),
        (1, 2),
        (0, double.minPositive),
        ({'a': 1}, {'a': 2}),
        ('banana', 'apple'),
        (null, null),
        ([1], [2]),
        ({1, 2}, <int>{}),
        ({1, 2}, {1, 2, 3}),
        ({'a': 0}, {'b': 0}),
        (Uint8List.fromList([97, 98, 99]), Uint8List.fromList([97, 98, 100])),
        ({'a': 1, 'b': 2}, containsPair('a', 2)),
        ([1, 3], containsAll([1, 2])),
        ('abd', contains('bc')),
        ('abd', matches(RegExp('bc', caseSensitive: false))),
        (null, isNotNull),
        (null, isA<Function>()),
      ];
      for (final (a, (actual, expected)) in failing.indexed) {
        test('{pass: false} expect().toEqual() #$a', () {
          fails(() => expect(actual, equals(expected)));
          expect(actual, isNot(equals(expected)));
        }, skip: a == 5 ? undefinedSkip : null);
      }

      final passing = <(Object?, Object?)>[
        (true, true),
        (1, 1),
        // NaN nunca e == a NaN em Dart; `isNaN` e o equivalente.
        (double.nan, isNaN),
        ('abc', 'abc'),
        ([1], [1]),
        (<String, Object?>{}, <String, Object?>{}),
        ({'a': 99}, {'a': 99}),
        (<int>{}, <int>{}),
        ({1, 2}, {1, 2}),
        ({1, 2}, {2, 1}),
        (<String, Object?>{}, <String, Object?>{}),
        (Uint8List.fromList([97, 98, 99]), Uint8List.fromList([97, 98, 99])),
        ({'a': 1, 'b': 2}, containsPair('a', 1)),
        ([1, 2, 3], containsAll([2, 3])),
        ('abcd', contains('bc')),
        ('abcd', matches('bc')),
        (true, isNotNull),
        (() {}, isA<Function>()),
      ];
      for (final (a, (actual, expected)) in passing.indexed) {
        test('{pass: true} expect().toEqual() #$a', () {
          expect(actual, equals(expected));
          fails(() => expect(actual, isNot(equals(expected))));
        });
      }

      test(
          'assertion error matcherResult property contains matcher name, expected and actual values',
          () {
        final actual = {'a': 1};
        final expected = {'a': 2};
        try {
          expect(actual, equals(expected));
          fail('nao falhou');
        } on TestFailure catch (error) {
          expect(error.message, contains("Expected: {'a': 2}"));
          expect(error.message, contains("Actual: {'a': 1}"));
        }
      });

      test('symbol based keys in arrays are processed correctly', () {},
          skip: 'API: lista Dart nao tem chaves Symbol');

      test('non-enumerable members should be skipped during equal', () {},
          skip: 'API: Dart nao tem propriedade nao enumeravel');

      test('objectContaining sample can be used multiple times', () {
        final expected = containsPair('b', 7);
        expect({'a': 1, 'b': 2}, isNot(expected));
        expect({'a': 3, 'b': 7}, expected);
      });

      group('cyclic object equality', () {
        test('properties with the same circularity are equal', () {
          final a = <String, Object?>{};
          a['x'] = a;
          final b = <String, Object?>{};
          b['x'] = b;
          expect(a, equals(b));
          expect(b, equals(a));
        },
            skip: 'API: equals de package:test nao detecta ciclos e para no '
                'limite de profundidade');

        test('properties with different circularity are not equal', () {
          final a = <String, Object?>{};
          a['x'] = {'y': a};
          final b = <String, Object?>{};
          final bx = <String, Object?>{};
          b['x'] = bx;
          bx['y'] = bx;
          expect(a, isNot(equals(b)));
          expect(b, isNot(equals(a)));
        });
      });
    });

    group('.toBeInstanceOf()', () {
      final passing = <(Object?, Matcher)>[
        (<Object?, Object?>{}, isA<Map>()),
        (<Object?>[], isA<List>()),
        (A(), isA<A>()),
        (C(), isA<B>()),
        (E(), isA<B>()),
      ];
      for (final (i, (a, b)) in passing.indexed) {
        test('passing instanceof #$i', () {
          fails(() => expect(a, isNot(b)));
          expect(a, b);
        });
      }

      final failing = <(Object?, Matcher)>[
        ('a', isA<String>()),
        (1, isA<num>()),
        (true, isA<bool>()),
        (A(), isA<B>()),
      ];
      for (final (i, (a, b)) in failing.indexed) {
        test('failing instanceof #$i', () {
          fails(() => expect(a, b));
          expect(a, isNot(b));
        },
            skip: i < 3
                ? 'API: em Dart primitivos sao instancias da propria classe'
                : null);
      }

      test('throws if constructor is not a function', () {},
          skip: 'API: isA<T>() recebe o tipo em tempo de compilacao');
    });

    group('.toBeTruthy(), .toBeFalsy()', () {
      const truthiness = 'API: Dart nao tem truthiness; so bool e verdadeiro '
          'ou falso';
      for (final (name, v) in <(String, Object?)>[
        ('[object Object]', <String, Object?>{}),
        ('', <Object?>[]),
        ('true', true),
        ('1', 1),
        ('a', 'a'),
        ('0.5', 0.5),
        ('[object Map]', <Object?, Object?>{}),
        ('() => {}', () {}),
        ('Infinity', double.infinity),
      ]) {
        test("'$name' is truthy", () {
          expect(v, isTrue);
          expect(v, isNot(isFalse));
          fails(() => expect(v, isNot(isTrue)));
          fails(() => expect(v, isFalse));
        }, skip: v is bool ? null : truthiness);
      }

      for (final (name, v) in <(String, Object?)>[
        ('false', false),
        ('null', null),
        ('NaN', double.nan),
        ('0', 0),
        ('', ''),
        ('undefined', null),
      ]) {
        test("'$name' is falsy", () {
          expect(v, isFalse);
          expect(v, isNot(isTrue));
          fails(() => expect(v, isTrue));
          fails(() => expect(v, isNot(isFalse)));
        }, skip: v is bool ? null : truthiness);
      }
    });

    group('.toBeNaN()', () {
      test('{pass: true}', () {
        for (final v in [
          double.nan,
          math.sqrt(-1),
          double.infinity - double.infinity,
          0 / 0
        ]) {
          expect(v, isNaN);
          fails(() => expect(v, isNot(isNaN)));
        }
      });

      test('throws', () {
        // undefined vira null.
        for (final v in <Object?>[
          1,
          '',
          null,
          null,
          <String, Object?>{},
          <Object?>[],
          0.2,
          0,
          double.infinity,
          double.negativeInfinity
        ]) {
          fails(() => expect(v, isNaN));
          expect(v, isNot(isNaN));
        }
      });
    });

    group('.toBeNull()', () {
      for (final (name, v) in <(String, Object?)>[
        ('[object Object]', <String, Object?>{}),
        ('', <Object?>[]),
        ('true', true),
        ('1', 1),
        ('a', 'a'),
        ('0.5', 0.5),
        ('[object Map]', <Object?, Object?>{}),
        ('() => {}', () {}),
        ('Infinity', double.infinity),
      ]) {
        test("fails for '$name'", () {
          expect(v, isNot(isNull));
          fails(() => expect(v, isNull));
        });
      }

      test('fails for null with .not', () {
        fails(() => expect(null, isNot(isNull)));
      });

      test('pass for null', () {
        expect(null, isNull);
      });
    });

    group('.toBeDefined(), .toBeUndefined()', () {
      for (final name in [
        '[object Object]',
        '',
        'true',
        '1',
        'a',
        '0.5',
        '[object Map]',
        '() => {}',
        'Infinity',
      ]) {
        test("'$name' is defined", () {}, skip: undefinedSkip);
      }

      test('undefined is undefined', () {}, skip: undefinedSkip);
    });

    group(
        '.toBeGreaterThan(), .toBeLessThan(), .toBeGreaterThanOrEqual(), .toBeLessThanOrEqual()',
        () {
      for (final (name, small, big) in <(String, num, num)>[
        ('1 and 2', 1, 2),
        ('-Infinity and Infinity', double.negativeInfinity, double.infinity),
        (
          '5e-324 and 1.7976931348623157e+308',
          double.minPositive,
          double.maxFinite
        ),
        ('0.1 and 0.2', 0.1, 0.2),
      ]) {
        test('comparing $name', () {
          expect(small, lessThan(big));
          expect(big, isNot(lessThan(small)));
          expect(big, greaterThan(small));
          expect(small, isNot(greaterThan(big)));
          expect(small, lessThanOrEqualTo(big));
          expect(big, isNot(lessThanOrEqualTo(small)));
          expect(big, greaterThanOrEqualTo(small));
          expect(small, isNot(greaterThanOrEqualTo(big)));

          fails(() => expect(small, greaterThan(big)));
          fails(() => expect(small, isNot(lessThan(big))));
          fails(() => expect(big, isNot(greaterThan(small))));
          fails(() => expect(big, lessThan(small)));
          fails(() => expect(small, greaterThanOrEqualTo(big)));
          fails(() => expect(small, isNot(lessThanOrEqualTo(big))));
          fails(() => expect(big, isNot(greaterThanOrEqualTo(small))));
          fails(() => expect(big, lessThanOrEqualTo(small)));
        });
      }

      test('can compare BigInt to Numbers', () {
        // Em Dart BigInt so se compara com BigInt.
        final a = BigInt.from(2);
        expect(a, greaterThan(BigInt.from(1)));
        expect(a, greaterThanOrEqualTo(BigInt.from(2)));
        expect(BigInt.from(2), lessThanOrEqualTo(a));
        expect(a, lessThan(BigInt.from(3)));
        expect(a, lessThanOrEqualTo(BigInt.from(2)));
      });

      for (final (name, n1, n2) in <(String, num, num)>[
        ('[1, 1]', 1, 1),
        ('[5e-324, 5e-324]', double.minPositive, double.minPositive),
        ('[Infinity, Infinity]', double.infinity, double.infinity),
        (
          '[-Infinity, -Infinity]',
          double.negativeInfinity,
          double.negativeInfinity
        ),
      ]) {
        test('equal numbers: $name', () {
          expect(n1, greaterThanOrEqualTo(n2));
          expect(n1, lessThanOrEqualTo(n2));
          fails(() => expect(n1, isNot(greaterThanOrEqualTo(n2))));
          fails(() => expect(n1, isNot(lessThanOrEqualTo(n2))));
        });
      }
    });

    group('.toContain(), .toContainEqual()', () {
      final typedArray = Int8List(2);
      typedArray[0] = 0;
      typedArray[1] = 1;

      test('iterable', () {
        Iterable<int> iterable() sync* {
          yield 1;
          yield 2;
          yield 3;
        }

        expect(iterable(), contains(2));
        expect(iterable(), contains(equals(2)));
        fails(() => expect(iterable(), isNot(contains(1))));
        fails(() => expect(iterable(), isNot(contains(equals(1)))));
      });

      // undefined vira null.
      final containing = <(Object?, Object?)>[
        ([1, 2, 3, 4], 1),
        (['a', 'b', 'c', 'd'], 'a'),
        ([null, null], null),
        ([null, null], null),
        ('abcdef', 'abc'),
        ('11112111', '2'),
        ({'abc', 'def'}, 'abc'),
        (typedArray, 1),
      ];
      for (final (i, (list, v)) in containing.indexed) {
        test('contains #$i', () {
          expect(list, contains(v));
          fails(() => expect(list, isNot(contains(v))));
        });
      }

      // toContain compara por identidade: `[]` e `{}` novos nao estao na
      // lista. O `contains` de package:test usa `==`, que para List e Map e
      // identidade.
      final notContaining = <(Object?, Object?)>[
        ([1, 2, 3], 4),
        ([null, null], 1),
        ([<String, Object?>{}, <Object?>[]], <Object?>[]),
        ([<String, Object?>{}, <Object?>[]], <String, Object?>{}),
      ];
      for (final (i, (list, v)) in notContaining.indexed) {
        test('does not contain #$i', () {
          expect(list, isNot(contains(v)));
          fails(() => expect(list, contains(v)));
        });
      }

      test('error cases', () {
        fails(() => expect(null, contains(1)));
      });

      final containingEqual = <(Object?, Object?)>[
        ([1, 2, 3, 4], 1),
        (['a', 'b', 'c', 'd'], 'a'),
        ([null, null], null),
        (
          [
            {'a': 'b'},
            {'a': 'c'}
          ],
          {'a': 'b'}
        ),
        ({1, 2, 3, 4}, 1),
      ];
      for (final (i, (list, v)) in containingEqual.indexed) {
        test('contains a value equal #$i', () {
          expect(list, contains(equals(v)));
          fails(() => expect(list, isNot(contains(equals(v)))));
        });
      }

      test('error cases for toContainEqual', () {
        fails(() => expect(null, contains(equals(1))));
      });
    });

    group('.toBeCloseTo', () {
      // toBeCloseTo(n, p) passa com |a - n| < 10^-p / 2; p vale 2 por padrao.
      Matcher closeToPrecision(num n, [int p = 2]) =>
          closeTo(n, math.pow(10, -p) / 2);
      const infinity = 'API: closeTo de package:test calcula Infinity - '
          'Infinity (NaN) e nao trata infinitos iguais como proximos';

      for (final (name, n1, n2) in <(String, num, num)>[
        ('0', 0, 0),
        ('0.001', 0, 0.001),
        ('1.229', 1.23, 1.229),
        ('1.226', 1.23, 1.226),
        ('1.234', 1.23, 1.234),
        ('Infinity', double.infinity, double.infinity),
        ('-Infinity', double.negativeInfinity, double.negativeInfinity),
      ]) {
        test('{pass: true} expect(${_js(n1)}).toBeCloseTo($name)', () {
          expect(n1, closeToPrecision(n2));
          fails(() => expect(n1, isNot(closeToPrecision(n2))));
        }, skip: n1.isInfinite ? infinity : null);
      }

      for (final (name, n1, n2) in <(String, num, num)>[
        ('0.01', 0, 0.01),
        ('1.23', 1, 1.23),
        ('-Infinity', double.infinity, double.negativeInfinity),
        ('1.23', double.infinity, 1.23),
        ('-1.23', double.negativeInfinity, -1.23),
      ]) {
        test('{pass: false} expect(${_js(n1)}).toBeCloseTo($name)', () {
          expect(n1, isNot(closeToPrecision(n2)));
          fails(() => expect(n1, closeToPrecision(n2)));
        });
      }

      for (final (name, n1, n2, p) in <(String, num, num, int)>[
        ('expect(0).toBeCloseTo(0.1, 0)', 0, 0.1, 0),
        ('expect(0).toBeCloseTo(0.0001, 3)', 0, 0.0001, 3),
        ('expect(0).toBeCloseTo(0.000004, 5)', 0, 0.000004, 5),
        ('expect(2.0000002).toBeCloseTo(2, 5)', 2.0000002, 2, 5),
      ]) {
        test('{pass: true} $name', () {
          expect(n1, closeToPrecision(n2, p));
          fails(() => expect(n1, isNot(closeToPrecision(n2, p))));
        });
      }
    });

    group('.toMatch()', () {
      // toMatch com string procura a substring; com RegExp, o padrao.
      for (final (name, n1, n2) in <(String, String, Matcher)>[
        ('expect(foo).toMatch(foo)', 'foo', contains('foo')),
        (
          'expect(Foo bar).toMatch(/^foo/i)',
          'Foo bar',
          matches(RegExp('^foo', caseSensitive: false))
        ),
      ]) {
        test('{pass: true} $name', () {
          expect(n1, n2);
          fails(() => expect(n1, isNot(n2)));
        });
      }

      for (final (name, n1, n2) in <(String, String, Matcher)>[
        ('[bar, foo]', 'bar', contains('foo')),
        ('[bar, /foo/]', 'bar', matches(RegExp('foo'))),
      ]) {
        test('throws: $name', () {
          fails(() => expect(n1, n2));
        });
      }

      for (final (i, n1) in <Object?>[
        1,
        <String, Object?>{},
        <Object?>[],
        true,
        RegExp('foo', caseSensitive: false),
        () {},
        null,
      ].indexed) {
        test('throws if non String actual value passed #$i', () {
          fails(() => expect(n1, contains('foo')));
          fails(() => expect(n1, matches('foo')));
        });
      }

      for (final (i, n2) in <Object?>[
        1,
        <String, Object?>{},
        <Object?>[],
        true,
        () {},
        null,
      ].indexed) {
        test('throws if non String/RegExp expected value passed #$i', () {
          fails(() => expect('foo', contains(n2)));
        });
      }

      test('escapes strings properly', () {
        expect('this?: throws', contains('this?: throws'));
      });

      test('does not maintain RegExp state between calls', () {
        final regex = RegExp(r'f\d+', caseSensitive: false);
        expect('f123', matches(regex));
        expect('F456', matches(regex));
        // `regex.lastIndex`: RegExp de Dart nao guarda estado entre buscas.
      });
    });

    group('.toHaveLength', () {
      final passing = <(String, Object?, int)>[
        ('2', [1, 2], 2),
        ('0', <Object?>[], 0),
        ('2', ['a', 'b'], 2),
        ('3', 'abc', 3),
        ('0', '', 0),
        ('0', () {}, 0),
      ];
      for (final (i, (name, received, length)) in passing.indexed) {
        test('{pass: true} toHaveLength($name) #$i', () {
          expect(received, hasLength(length));
          fails(() => expect(received, isNot(hasLength(length))));
        },
            skip: i == 5
                ? 'API: funcao Dart nao tem length (aridade, em JS)'
                : null);
      }

      final failing = <(String, Object?, int)>[
        ('3', [1, 2], 3),
        ('1', <Object?>[], 1),
        ('99', ['a', 'b'], 99),
        ('66', 'abc', 66),
        ('1', '', 1),
      ];
      for (final (i, (name, received, length)) in failing.indexed) {
        test('{pass: false} toHaveLength($name) #$i', () {
          expect(received, isNot(hasLength(length)));
          fails(() => expect(received, hasLength(length)));
        });
      }

      test('error cases', () {
        // expect({ a: 9 }).toHaveLength(1): um Map de Dart tem length, e
        // `{'a': 9}` tem length 1; o objeto sem length e um Object.
        fails(() => expect(Object(), hasLength(1)));
        fails(() => expect(0, hasLength(1)));
        // expect(undefined).not.toHaveLength(1): o `hasLength` de
        // package:test so diz "nao tem esse length" de um valor sem length,
        // entao o `isNot` dele passa com null.
        expect(null, isNot(hasLength(1)));
      });
    });

    group('.toHaveProperty()', () {
      // O caminho 'a.b.c.d' (ou ['a', 'b', 'c', 'd']) vira um `hasKey` por
      // nivel; um indice de lista, um `at`.
      final withValue = <Matcher>[
        hasKey('a', hasKey('b', hasKey('c', hasKey('d', 1)))),
        hasKey('a', hasKey('b', hasKey('c', hasKey('d', 1)))),
        hasKey('a.b.c.d', 1),
        hasKey('a', hasKey('b', at(1, 2))),
        hasKey('a', hasKey('b', at(1, isA<num>()))),
        hasKey('a', 0),
        hasKey('a', hasKey('b', null)),
        hasKey('a', hasKey('b', {'c': 5})),
        hasKey('a', hasKey('b', at(0, hasKey('c', at(0, hasKey('d', 1)))))),
        hasKey('', 1),
      ];
      final withValueObjects = <Object?>[
        {
          'a': {
            'b': {
              'c': {'d': 1}
            }
          }
        },
        {
          'a': {
            'b': {
              'c': {'d': 1}
            }
          }
        },
        {'a.b.c.d': 1},
        {
          'a': {
            'b': [1, 2, 3]
          }
        },
        {
          'a': {
            'b': [1, 2, 3]
          }
        },
        {'a': 0},
        {
          'a': {'b': null}
        },
        {
          'a': {
            'b': {'c': 5}
          }
        },
        {
          'a': {
            'b': [
              {
                'c': [
                  {'d': 1}
                ]
              }
            ]
          }
        },
        {'': 1},
      ];
      for (final (i, m) in withValue.indexed) {
        test('{pass: true} toHaveProperty with value #$i', () {
          final obj = withValueObjects[i];
          expect(obj, m);
          fails(() => expect(obj, isNot(m)));
        });
      }

      final notWithValue = <(Object?, Matcher)>[
        (
          {
            'a': {
              'b': {
                'c': {'d': 1}
              }
            }
          },
          hasKey('a', hasKey('b', hasKey('ttt', hasKey('d', 1))))
        ),
        (
          {
            'a': {
              'b': {
                'c': {'d': 1}
              }
            }
          },
          hasKey('a', hasKey('b', hasKey('c', hasKey('d', 2))))
        ),
        ({'a.b.c.d': 1}, hasKey('a', hasKey('b', hasKey('c', hasKey('d', 2))))),
        (
          {
            'a': {
              'b': {'c': <String, Object?>{}}
            }
          },
          hasKey('a', hasKey('b', hasKey('c', hasKey('d', 1))))
        ),
        ({'a': 1}, hasKey('a', hasKey('b', hasKey('c', hasKey('d', 5))))),
        (<String, Object?>{}, hasKey('a', 'test')),
        (
          {
            'a': {'b': 3}
          },
          hasKey('a', hasKey('b', null))
        ),
      ];
      for (final (i, (obj, m)) in notWithValue.indexed) {
        test('{pass: false} toHaveProperty with value #$i', () {
          fails(() => expect(obj, m));
          expect(obj, isNot(m));
        });
      }

      final withoutValue = <(Object?, Matcher)>[
        (
          {
            'a': {
              'b': {
                'c': {'d': 1}
              }
            }
          },
          hasKey('a', hasKey('b', hasKey('c', hasKey('d'))))
        ),
        (
          {
            'a': {
              'b': {
                'c': {'d': 1}
              }
            }
          },
          hasKey('a', hasKey('b', hasKey('c', hasKey('d'))))
        ),
        ({'a.b.c.d': 1}, hasKey('a.b.c.d')),
        ({'a': 0}, hasKey('a')),
        (
          {
            'a': {'b': null}
          },
          hasKey('a', hasKey('b'))
        ),
      ];
      for (final (i, (obj, m)) in withoutValue.indexed) {
        test('{pass: true} toHaveProperty without value #$i', () {
          expect(obj, m);
          fails(() => expect(obj, isNot(m)));
        });
      }

      final notWithoutValue = <(Object?, Matcher)>[
        (
          {
            'a': {
              'b': {'c': <String, Object?>{}}
            }
          },
          hasKey('a', hasKey('b', hasKey('c', hasKey('d'))))
        ),
        ({'a': 1}, hasKey('a', hasKey('b', hasKey('c', hasKey('d'))))),
        (<String, Object?>{}, hasKey('a')),
      ];
      for (final (i, (obj, m)) in notWithoutValue.indexed) {
        test('{pass: false} toHaveProperty without value #$i', () {
          fails(() => expect(obj, m));
          expect(obj, isNot(m));
        });
      }

      for (final (i, (obj, m)) in <(Object?, Matcher)>[
        (null, hasKey('a', hasKey('b'))),
        (null, hasKey('a')),
      ].indexed) {
        test('{error} toHaveProperty #$i', () {
          fails(() => expect(obj, m));
        });
      }
      for (var i = 2; i < 5; i++) {
        test('{error} toHaveProperty #$i', () {},
            skip: 'API: o caminho da propriedade e tipado; undefined, null e '
                'numero nao sao caminho');
      }
    });

    group('.toMatchObject()', () {
      Matcher hasMessage(String message) =>
          isA<CustomError>().having((e) => e.message, 'message', message);

      // Cada objeto esperado vira as chaves que ele exige (`hasKey` por
      // nivel); listas, Set e Date comparam por igualdade, como no jest.
      final passing = <(Object?, Matcher)>[
        ({'a': 'b', 'c': 'd'}, hasKey('a', 'b')),
        ({'a': 'b', 'c': 'd'}, allOf(hasKey('a', 'b'), hasKey('c', 'd'))),
        (
          {
            'a': 'b',
            't': {
              'x': {'r': 'r'},
              'z': 'z'
            }
          },
          allOf(hasKey('a', 'b'), hasKey('t', hasKey('z', 'z')))
        ),
        (
          {
            'a': [3, 4, 5],
            'b': 'b'
          },
          hasKey('a', [3, 4, 5])
        ),
        ({'a': 1, 'c': 2}, hasKey('a', isA<num>())),
        ({1, 2}, equals({1, 2})),
        (DateTime.utc(2015, 11, 30), equals(DateTime.utc(2015, 11, 30))),
        ({'a': null, 'b': 'b'}, hasKey('a', null)),
        ({'a': null, 'b': 'b'}, hasKey('a', null)),
        ([1, 2], equals([1, 2])),
        (CustomError('foo'), hasMessage('foo')),
        (CustomError('bar'), hasMessage('bar')),
      ];
      for (final (i, (a, b)) in passing.indexed) {
        test('{pass: true} toMatchObject #$i', () {
          expect(a, b);
          fails(() => expect(a, isNot(b)));
        });
      }

      final failing = <(Object?, Matcher)>[
        ({'a': 'b', 'c': 'd'}, hasKey('e', 'b')),
        ({'a': 'b', 'c': 'd'}, allOf(hasKey('a', 'b!'), hasKey('c', 'd'))),
        ({'a': 'a', 'c': 'd'}, hasKey('a', isA<num>())),
        (
          {
            'a': [3, 4, 5],
            'b': 'b'
          },
          hasKey('a', [3, 4, 5, 6])
        ),
        ([1, 2], equals([1, 3])),
        ({1, 2}, equals({2})),
        (CustomError('foo'), hasMessage('bar')),
      ];
      for (final (i, (a, b)) in failing.indexed) {
        test('{pass: false} toMatchObject #$i', () {
          expect(a, isNot(b));
          fails(() => expect(a, b));
        });
      }

      final throwing = <(Object?, Matcher?)>[
        // toMatchObject({}) exige so um objeto: `isA<Map>()`.
        (null, isA<Map>()),
        (4, isA<Map>()),
        ('44', isA<Map>()),
        (true, isA<Map>()),
        (null, isA<Map>()),
        (<String, Object?>{}, null),
        (<String, Object?>{}, null),
      ];
      for (final (i, (a, b)) in throwing.indexed) {
        test('throws toMatchObject #$i', () {
          fails(() => expect(a, b!));
        },
            skip: b == null
                ? 'API: o objeto esperado e tipado; null e numero nao sao '
                    'objeto esperado'
                : null);
      }

      test('does not match properties up in the prototype chain', () {},
          skip: 'API: Dart nao tem cadeia de prototype');
    });

    group('.toThrow()', () {
      test('to throw or not to throw', () {
        expect(() => throw CustomError('apple'), throwsA(anything));
        expect(() {}, returnsNormally);
      });

      test('substring passes', () {
        expect(() => throw CustomError('apple'),
            throwsWithMessage(contains('apple')));
        expect(() => throw CustomError('banana'),
            isNot(throwsWithMessage(contains('apple'))));
        expect(() {}, isNot(throwsWithMessage(contains('apple'))));
      });

      test('substring fails when did not throw', () {
        fails(() => expect(() {}, throwsWithMessage(contains('apple'))));
      });

      test('substring fails when message did not match', () {
        fails(() => expect(() => throw CustomError('apple'),
            throwsWithMessage(contains('banana'))));
      });

      test('regexp passes', () {
        expect(() => throw CustomError('apple'),
            throwsWithMessage(matches(RegExp('apple'))));
        expect(() => throw CustomError('banana'),
            isNot(throwsWithMessage(matches(RegExp('apple')))));
        expect(() {}, isNot(throwsWithMessage(matches(RegExp('apple')))));
      });

      test('regexp fails when did not throw', () {
        fails(() => expect(() {}, throwsWithMessage(matches(RegExp('apple')))));
      });

      test('error class passes', () {
        expect(() => throw Err('apple'), throwsA(isA<Err>()));
        expect(() => throw Err('apple'), throwsA(isA<CustomError>()));
        expect(() => throw Err('apple'), isNot(throwsA(isA<Err2>())));
      });

      test('object with message passes', () {
        expect(() => throw CustomError('apple'), throwsWithMessage('apple'));
        expect(() => throw CustomError('banana'),
            isNot(throwsWithMessage('apple')));
      });

      test('properly escapes strings when matching against errors', () {
        expect(() => throw CustomError('"this"? throws.'),
            throwsWithMessage(contains('"this"? throws.')));
      });

      test('error message and cause properties', () {
        final errorCause = CustomError('cause');
        final error = CustomError('message', cause: errorCause);
        expect(
            () => throw error,
            throwsA(isA<CustomError>()
                .having((e) => e.message, 'message', 'message')
                .having((e) => e.cause, 'cause', same(errorCause))));
      });
    });

    group('asymmetric matchers', () {
      test('Any matches primitives', () {
        expect('jest', isA<String>());
        expect(1, isA<num>());
        expect(() {}, isA<Function>());
        expect(true, isA<bool>());
        expect(<String, Object?>{}, isA<Object>());
        expect(<Object?>[], isA<List>());
      });

      test('Any throws when called with empty constructor', () {},
          skip: 'API: isA<T>() recebe o tipo em tempo de compilacao');

      test('Anything matches any type', () {
        expect('jest', isNotNull);
        expect(1, isNotNull);
        expect(() {}, isNotNull);
        expect(true, isNotNull);
        expect(<String, Object?>{}, isNotNull);
        expect(<Object?>[], isNotNull);
      });

      test('Anything does not match null and undefined', () {
        expect(null, isNot(isNotNull));
      });

      test('ArrayContaining matches', () {
        expect(['foo'], containsAll(['foo']));
        expect(['foo', 'bar'], containsAll(['foo']));
      });

      test('ArrayContaining does not match', () {
        expect(['bar'], isNot(containsAll(['foo'])));
      });

      test('ObjectContaining matches', () {
        expect({'foo': 'foo', 'jest': 'jest'}, containsPair('foo', 'foo'));
        expect({'foo': null}, containsPair('foo', null));
      });

      test('ObjectContaining does not match', () {
        expect({'bar': 'bar'}, isNot(containsPair('foo', 'foo')));
        expect({'foo': 'foox'}, isNot(containsPair('foo', 'foo')));
        expect(<String, Object?>{}, isNot(containsPair('foo', null)));
      });

      test('ObjectContaining throws for non-objects', () {},
          skip: 'API: containsPair e tipado; nao ha objeto esperado que nao '
              'seja chave e valor');

      test('StringContaining matches string against string', () {
        expect('queen*', contains('en*'));
        expect('queue', isNot(contains('en*')));
      });

      test('StringMatching matches string against regexp', () {
        expect('queen', matches(RegExp('en')));
        expect('queue', isNot(matches(RegExp('en'))));
      });

      test('StringMatching matches string against string', () {
        expect('queen', matches('en'));
        expect('queue', isNot(matches('en')));
      });

      // closeTo(n, p) passa com |a - n| < 10^-p / 2; p vale 2 por padrao.
      Matcher near(num n, [int p = 2]) => closeTo(n, math.pow(10, -p) / 2);

      test('closeTo matches', () {
        expect(0, near(0));
        expect(0.001, near(0));
        expect(1.229, near(1.23));
        // expect(Infinity).toEqual(expect.closeTo(Infinity)): o closeTo de
        // package:test calcula Infinity - Infinity (NaN) e reprova.
      });

      test('closeTo does not match', () {
        expect(0.01, isNot(near(0)));
        expect(1.23, isNot(near(1)));
        expect(double.infinity, isNot(near(double.negativeInfinity)));
      });

      test('closeTo with precision', () {
        expect(0.1, near(0, 0));
        expect(0.0001, near(0, 3));
        expect(0.000004, near(0, 5));
      });

      test('closeTo throws if expected is not number', () {},
          skip: 'API: closeTo recebe num em tempo de compilacao');

      test('arrayOf matches', () {
        expect([1], everyElement(1));
        expect([1, 1, 1], everyElement(1));
        expect([
          {'a': 1},
          {'a': 1}
        ], everyElement({'a': 1}));
        expect(['a', 'b', 'c'], everyElement(isA<String>()));
      });

      test('arrayOf does not match', () {
        expect([2], isNot(everyElement(1)));
        expect([1, 2], isNot(everyElement(1)));
        expect('not an array', isNot(everyElement(1)));
        expect(<String, Object?>{}, isNot(everyElement(1)));
        expect([1, 2], isNot(everyElement(isA<String>())));
      });
    });
  });
}

/// O numero como `String(n)` de JS o escreve no nome do teste.
String _js(num n) {
  if (n == double.infinity) return 'Infinity';
  if (n == double.negativeInfinity) return '-Infinity';
  if (n == n.truncate()) return '${n.truncate()}';
  return '$n';
}
