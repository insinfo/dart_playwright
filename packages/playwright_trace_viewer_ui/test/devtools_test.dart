// Part of the Dart port of the Playwright trace viewer UI.

/// "Copy as cURL" and "Copy as Fetch".
///
/// Escaping is the only thing these two do, and a command that looks right and
/// quotes wrong gets pasted into a shell. So the cases here are the nasty
/// ones -- quotes, backslashes, newlines, control characters, `%` before an
/// environment variable name -- rather than the happy path.
library;

import 'package:playwright_trace_viewer_ui/src/third_party/devtools.dart';
import 'package:test/test.dart';

CurlRequest req({
  String url = 'http://example.com/a',
  String method = 'GET',
  List<HarHeader> headers = const [],
  bool hasCookies = false,
  String? postData,
}) =>
    (
      url: url,
      method: method,
      headers: headers,
      hasCookies: hasCookies,
      postData: postData
    );

void main() {
  group('escapeStringPosix', () {
    test('Deve usar aspas simples no caso comum', () {
      expect(escapeStringPosix('abc def'), "'abc def'");
    });

    test('Deve trocar para ANSI-C quando ha aspa simples', () {
      // Uma aspa simples nao pode viver dentro de aspas simples no shell.
      expect(escapeStringPosix("it's"), r"$'it\'s'");
    });

    test('Deve escapar a exclamacao em \\u, nao deixa-la crua', () {
      // Surpreendente e de proposito: no upstream o `!` esta na mesma classe
      // dos caracteres de controle, entao alem de disparar o modo ANSI-C ele
      // proprio vira `!`. O `!` dispara expansao de historico no bash
      // interativo, e e por isso que nao passa inteiro.
      expect(escapeStringPosix('oi!'), r"$'oi\u0021'");
    });

    test('Deve escapar quebra de linha e retorno', () {
      expect(escapeStringPosix('a\nb'), r"$'a\nb'");
      expect(escapeStringPosix('a\rb'), r"$'a\rb'");
    });

    test('Deve escapar caractere de controle em \\u com quatro digitos', () {
      expect(escapeStringPosix('a\x01b'), r"$'a\u0001b'");
      expect(escapeStringPosix('a\x7fb'), r"$'a\u007fb'");
    });

    test('Deve dobrar a barra invertida', () {
      expect(escapeStringPosix('a\\b!'), r"$'a\\b\u0021'");
    });

    test('Deve deixar acentos em paz', () {
      // Nao sao de controle, entao a forma simples serve.
      expect(escapeStringPosix('ação'), "'ação'");
    });
  });

  group('escapeStringWin', () {
    test('Deve envolver em aspas com acento circunflexo', () {
      expect(escapeStringWin('abc'), '^"abc^"');
    });

    test('Deve dobrar a barra e depois dar circunflexo em cada uma', () {
      // Duas passadas, nessa ordem: primeiro a barra vira duas, e so entao a
      // classe geral poe `^` na frente de tudo que nao e alfanumerico --
      // inclusive das duas barras. Parece errado e e o que o cmd.exe e o
      // parser do runtime C da Microsoft precisam ver.
      expect(escapeStringWin(r'a\b'), r'^"a^\^\b^"');
      // A aspa vira barra-aspa, e entao os dois caracteres ganham `^`.
      expect(escapeStringWin('a"b'), r'^"a^\^"b^"');
    });

    test('Deve dobrar o escape de % que inicia nome de variavel', () {
      // `%PATH%` viraria o valor da variavel se passasse cru, entao ganha um
      // `^` extra entre o `%` e a letra.
      expect(escapeStringWin('%PATH%'), contains('%^PATH'));
      // Um `%` que nao inicia nome nao recebe esse tratamento: fica so com o
      // `^` da classe geral, na frente dele.
      expect(escapeStringWin('100%'), '^"100^%^"');
    });

    test('Deve virar quebra de linha em circunflexo e duas quebras', () {
      expect(escapeStringWin('a\nb'), '^"a^\n\nb^"');
    });

    test('Deve trocar caractere fora de ASCII imprimivel por espaco', () {
      // Nao ha como digitar o literal numa linha de comando, e deixa-lo
      // passar permitiria injecao. O `^` que a classe geral ja tinha posto
      // na frente dele permanece: a troca substitui o caractere, nao o
      // escape.
      expect(escapeStringWin('a\x01b'), '^"a^ b^"');
    });
  });

  group('generateCurlCommand', () {
    test('Deve emitir o GET mais simples possivel', () {
      expect(generateCurlCommand(req(), platform: CurlPlatform.unix),
          "curl 'http://example.com/a'");
    });

    test('Deve escapar chaves e colchetes da URL', () {
      // O shell expandiria `{a,b}` em duas palavras.
      expect(
          generateCurlCommand(req(url: 'http://e.com/{a}[b]'),
              platform: CurlPlatform.unix),
          r"curl 'http://e.com/\{a\}\[b\]'");
    });

    test('Deve inferir POST quando ha corpo, sem -X', () {
      final out = generateCurlCommand(req(method: 'POST', postData: 'x=1'),
          platform: CurlPlatform.unix);
      expect(out, contains("--data-raw 'x=1'"));
      expect(out, isNot(contains('-X')),
          reason: 'POST com corpo ja e o metodo inferido');
    });

    test('Deve passar -X para um metodo que nao se infere', () {
      expect(
          generateCurlCommand(req(method: 'DELETE'),
              platform: CurlPlatform.unix),
          contains("-X 'DELETE'"));
    });

    test('Deve mandar cookie por -b e o resto por -H', () {
      final out = generateCurlCommand(
          req(headers: [
            (name: 'Cookie', value: 'a=1'),
            (name: 'X-Foo', value: 'bar'),
          ]),
          platform: CurlPlatform.unix);
      expect(out, contains("-b 'a=1'"));
      expect(out, contains("-H 'X-Foo: bar'"));
    });

    test('Deve terminar com ponto e virgula um header sem valor', () {
      // Sem o `;`, o curl entende "nao mande este header" em vez de
      // "mande vazio".
      expect(
          generateCurlCommand(req(headers: [(name: 'X-Empty', value: '  ')]),
              platform: CurlPlatform.unix),
          contains("-H 'X-Empty;'"));
    });

    test('Deve descartar os headers que o curl monta sozinho', () {
      final out = generateCurlCommand(
          req(headers: [
            (name: 'Host', value: 'e.com'),
            (name: 'Accept-Encoding', value: 'gzip'),
            (name: ':authority', value: 'e.com'),
          ]),
          platform: CurlPlatform.unix);
      expect(out, isNot(contains('Host')));
      expect(out, isNot(contains('Accept-Encoding')));
      expect(out, isNot(contains('authority')),
          reason: 'o prefixo ":" do SPDY e removido antes da comparacao');
    });

    test('Deve quebrar a linha a partir de tres argumentos', () {
      final curto =
          generateCurlCommand(req(method: 'PUT'), platform: CurlPlatform.unix);
      expect(curto, isNot(contains('\\\n')));
      final longo = generateCurlCommand(
          req(method: 'PUT', headers: [(name: 'A', value: '1')]),
          platform: CurlPlatform.unix);
      expect(longo, contains('\\\n  '));
    });

    test('Deve usar circunflexo na continuacao no Windows', () {
      final out = generateCurlCommand(
          req(method: 'PUT', headers: [(name: 'A', value: '1')]),
          platform: CurlPlatform.win);
      expect(out, contains('^\n  '));
    });
  });

  group('generateFetchCall', () {
    test('Deve emitir url, metodo, modo e credenciais', () {
      final out = generateFetchCall(req());
      expect(out, startsWith('fetch("http://example.com/a", {'));
      expect(out, contains('"method": "GET"'));
      expect(out, contains('"mode": "cors"'));
      expect(out, contains('"credentials": "omit"'));
    });

    test('Deve incluir credenciais quando ha cookie', () {
      expect(generateFetchCall(req(hasCookies: true)),
          contains('"credentials": "include"'));
      expect(
          generateFetchCall(
              req(headers: [(name: 'Authorization', value: 'x')])),
          contains('"credentials": "include"'));
    });

    test('Deve omitir os headers que o fetch recusa', () {
      final out = generateFetchCall(req(headers: [
        (name: 'Cookie', value: 'a=1'),
        (name: 'Host', value: 'e.com'),
        (name: 'User-Agent', value: 'x'),
        (name: ':method', value: 'GET'),
        (name: 'X-Ok', value: 'sim'),
      ]));
      expect(out, contains('"X-Ok": "sim"'));
      for (final proibido in ['Cookie', 'Host', 'User-Agent', ':method']) {
        expect(out, isNot(contains('"$proibido"')), reason: proibido);
      }
    });

    test('Deve juntar headers repetidos com virgula, como o navegador', () {
      expect(
          generateFetchCall(req(headers: [
            (name: 'Accept', value: 'a'),
            (name: 'Accept', value: 'b'),
          ])),
          contains('"Accept": "a, b"'));
    });

    test('Deve escapar o corpo como literal JSON', () {
      final out = generateFetchCall(req(postData: 'a"b\nc'));
      expect(out, contains(r'"body": "a\"b\nc"'));
    });

    test('Deve trazer o referer como referrer', () {
      expect(
          generateFetchCall(
              req(headers: [(name: 'Referer', value: 'http://r')])),
          contains('"referrer": "http://r"'));
    });
  });
}
