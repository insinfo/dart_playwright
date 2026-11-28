// Part of the Dart port of the Playwright trace viewer UI.

/// O painel de detalhes da requisicao, sem DOM: o que os botoes "Copy as
/// cURL", "Copy as Fetch" e "Copy as Playwright" copiam a partir de uma
/// entrada HAR do trace, e a formatacao dos corpos.
///
/// As saidas do "Copy as Playwright" sao as que o `codegen.ts` do upstream
/// produz para a mesma requisicao, conferidas a mao contra o fonte.
library;

import 'package:playwright_trace_viewer/playwright_trace_viewer.dart';
import 'package:playwright_trace_viewer_ui/src/third_party/devtools.dart'
    show CurlPlatform, generateCurlCommand, generateFetchCall;
import 'package:playwright_trace_viewer_ui/src/ui/network_details_model.dart';
import 'package:playwright_trace_viewer_ui/src/ui/request_codegen.dart';
import 'package:test/test.dart';

HarRequest _post() => HarRequest(
      method: 'POST',
      url: 'https://example.com/api/items?q=1&tag=a%20b&q=2',
      headers: [
        HarHeader(name: 'content-type', value: 'application/json'),
        HarHeader(name: 'x-it', value: "it's"),
        HarHeader(name: 'accept-encoding', value: 'gzip'),
      ],
      postData: HarPostData(mimeType: 'application/json', text: '{"a":1}'),
    );

HarRequest _get() => HarRequest(method: 'GET', url: 'https://example.com');

void main() {
  group('curlRequestFromHar', () {
    test('Deve levar url, metodo, cabecalhos e corpo para o gerador de cURL',
        () {
      final request = curlRequestFromHar(_post(), postData: '{"a":1}');
      expect(
          generateCurlCommand(request, platform: CurlPlatform.unix),
          "curl 'https://example.com/api/items?q=1&tag=a%20b&q=2' \\\n"
          "  -H 'content-type: application/json' \\\n"
          r"  -H $'x-it: it\'s' \"
          '\n'
          "  --data-raw '{\"a\":1}'");
    });

    test('Deve marcar credentials: include quando a requisicao tinha cookies',
        () {
      final har = _get()..cookies.add(HarCookie(name: 'sid', value: '1'));
      expect(generateFetchCall(curlRequestFromHar(har)),
          contains('"credentials": "include"'));
      expect(generateFetchCall(curlRequestFromHar(_get())),
          contains('"credentials": "omit"'));
    });

    test('Deve distinguir corpo ausente de corpo vazio', () {
      // `fetch` manda `body: ""` quando havia corpo vazio, e nada quando nao
      // havia corpo -- como o JSON.stringify do upstream descarta undefined.
      expect(generateFetchCall(curlRequestFromHar(_get())),
          isNot(contains('"body"')));
      expect(generateFetchCall(curlRequestFromHar(_get(), postData: '')),
          contains('"body": ""'));
    });

    test('Deve escolher o shell pelo navigator.platform', () {
      expect(curlPlatformFor('Win32'), CurlPlatform.win);
      expect(curlPlatformFor('MacIntel'), CurlPlatform.unix);
      expect(curlPlatformFor('Linux x86_64'), CurlPlatform.unix);
    });
  });

  group('Copy as Playwright', () {
    test('javascript', () {
      expect(
          getApiRequestCodegen('javascript')
              .generatePlaywrightRequestCall(_post(), '{"a":1}'),
          '''await page.request.post('https://example.com/api/items', {
  params: {
    q: '2',
    tag: 'a b'
  },
  data: '{"a":1}',
  headers: {
    'content-type': 'application/json',
    'x-it': 'it\\'s',
    'accept-encoding': 'gzip'
  }
});''');
      expect(
          getApiRequestCodegen('javascript')
              .generatePlaywrightRequestCall(_get(), null),
          "await page.request.get('https://example.com/');");
    });

    test('javascript: metodo sem atalho vira fetch, em minusculas', () {
      final options = HarRequest(method: 'OPTIONS', url: 'http://a.com/x');
      expect(
          getApiRequestCodegen('javascript')
              .generatePlaywrightRequestCall(options, null),
          '''await page.request.fetch('http://a.com/x', {
  method: 'options'
});''');
    });

    test('javascript: valor com quebra de linha vai para template literal', () {
      expect(
          getApiRequestCodegen('javascript')
              .generatePlaywrightRequestCall(_get(), 'a\nb'),
          '''await page.request.get('https://example.com/', {
  data: `a
b`
});''');
    });

    test('python', () {
      expect(
          getApiRequestCodegen('python')
              .generatePlaywrightRequestCall(_post(), '{"a":1}'),
          '''await page.request.post(
  "https://example.com/api/items",
  params={
    "q": "2",
    "tag": "a b"
  },
  data="{\\"a\\":1}",
  headers={
    "content-type": "application/json",
    "x-it": "it's",
    "accept-encoding": "gzip"
  }
)''');
      expect(
          getApiRequestCodegen('python')
              .generatePlaywrightRequestCall(_get(), null),
          'await page.request.get("https://example.com/")');
    });

    test('csharp', () {
      expect(
          getApiRequestCodegen('csharp').generatePlaywrightRequestCall(
              HarRequest(
                method: 'PUT',
                url: 'https://example.com/a?x=1',
                headers: [HarHeader(name: 'h', value: 'v')],
              ),
              null),
          '''await request.PutAsync("https://example.com/a", new() {
  Params = new() {
    ["x"] = "1"
  },
  Headers = new() {
    ["h"] = "v"
  }
});''');
    });

    test('java: cada par da query, repetidos inclusive', () {
      expect(
          getApiRequestCodegen('java')
              .generatePlaywrightRequestCall(_post(), '{"a":1}'),
          '''request.post("https://example.com/api/items", RequestOptions.create()
  .setQueryParam("q", "1")
  .setQueryParam("tag", "a b")
  .setQueryParam("q", "2")
  .setData("{\\"a\\":1}")
  .setHeader("content-type", "application/json")
  .setHeader("x-it", "it's")
  .setHeader("accept-encoding", "gzip")
);''');
    });

    test('dart: a API deste porte, com o metodo como foi gravado', () {
      expect(
          getApiRequestCodegen('dart')
              .generatePlaywrightRequestCall(_post(), r'{"price":"$1"}'),
          '''await page.request.post(
  'https://example.com/api/items',
  params: {
    'q': '2',
    'tag': 'a b',
  },
  data: '{"price":"\\\$1"}',
  headers: {
    'content-type': 'application/json',
    'x-it': 'it\\'s',
    'accept-encoding': 'gzip',
  },
);''');
      expect(
          getApiRequestCodegen('dart').generatePlaywrightRequestCall(
              HarRequest(method: 'OPTIONS', url: 'http://a.com/x'), null),
          '''await page.request.fetch(
  'http://a.com/x',
  method: 'OPTIONS',
);''');
      expect(
          getApiRequestCodegen('dart')
              .generatePlaywrightRequestCall(_get(), null),
          "await page.request.get('https://example.com/');");
    });

    test('linguagem sem gerador falha, como no upstream', () {
      expect(() => getApiRequestCodegen('jsonl'), throwsArgumentError);
    });
  });

  group('formatBody', () {
    test('Deve indentar JSON como JSON.stringify(_, null, 2)', () {
      expect(formatBody('{"a":[1,2],"b":{},"c":[]}', 'application/json'), '''{
  "a": [
    1,
    2
  ],
  "b": {},
  "c": []
}''');
    });

    test('Deve preservar inteiros grandes e o texto das strings', () {
      // O que o upstream consegue com JSON.rawJSON, e o dart2js perderia ao
      // passar por double.
      expect(
          formatBody(r'{"big":12345678901234567890,"s":"a\/b\"c"}',
              'application/vnd.api+json; charset=utf-8'),
          r'''{
  "big": 12345678901234567890,
  "s": "a\/b\"c"
}''');
    });

    test('Deve falhar em JSON invalido, para o selo de erro', () {
      expect(() => formatBody('{oops', 'application/json'), throwsA(anything));
      final result = formattedBody('{oops', 'application/json', true);
      expect(result.error, isTrue);
      expect(result.text, '{oops');
      expect(formattedBody('{oops', 'application/json', false).error, isFalse);
    });

    test('Deve indentar XML e decodificar formulario', () {
      expect(formatBody('<a><b>x</b><c/></a>', 'text/xml'),
          '<a>\n  <b>x</b>\n  <c/>\n</a>');
      expect(
          formatBody('a=1%202&b=%C3%A9', 'application/x-www-form-urlencoded'),
          'a=1 2&b=é');
      expect(formatBody('plain', 'text/plain'), 'plain');
      expect(formatBody('{"a":1}', null), '{"a":1}');
    });

    test('isJsonMimeType e isXmlMimeType seguem o mimeType.ts', () {
      expect(isJsonMimeType('application/json'), isTrue);
      expect(isJsonMimeType('application/problem+json'), isTrue);
      expect(isJsonMimeType('text/x-json; charset=utf-8'), isTrue);
      expect(isJsonMimeType('application/jsonp'), isFalse);
      expect(isXmlMimeType('application/atom+xml'), isTrue);
      expect(isXmlMimeType('text/html'), isFalse);
    });

    test('statusClass', () {
      expect(statusClass(200), 'green-circle');
      expect(statusClass(304), 'green-circle');
      expect(statusClass(302), 'yellow-circle');
      expect(statusClass(404), 'red-circle');
    });
  });
}
