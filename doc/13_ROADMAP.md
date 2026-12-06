# Roadmap

Última atualização: 2026-12-06. Versões no pub.dev: `playwright` 0.3.2 e
`playwright_test` 0.4.2; `playwright_core` 0.1.10; `playwright_protocol` e
`playwright_isomorphic` 0.1.3; `playwright_mcp` 0.1.2;
`playwright_trace_viewer` 0.1.2 e `playwright_trace_viewer_ui` 0.1.3.

Correções de 2026-12-06, terceira leva (achadas ao migrar o taleweaver):
um `expect` que falha num teste com artefatos volta a ser `TestFailure`, com
o stack do teste (na 0.4.1 virava `StateError` lançado do `fixtures.dart`), e
existe `dart run playwright show-trace`, que a doc do `playwright_test` já
citava. E o Chromium só entrega um popup depois do primeiro documento de
verdade, como o upstream: um popup `noopener` chegava no documento vazio e o
primeiro `evaluate` dele perdia o contexto (falha intermitente na CI Linux).

O que saiu em 2026-12-06, segunda leva:

- Sem dependências de terceiros, fora o que o `playwright_test` precisa do
  `test` e o `web` do viewer: `path`, `args`, o sha1 do `crypto`, `yaml`
  (com `source_span`, `string_scanner`, `term_glyph` e parte do
  `collection`) e o `image` foram copiados, com as licenças, em
  `lib/src/third_party/`; o zip é próprio (`playwright_isomorphic/zip.dart`);
  o WebSocket é o do `dart:io`; libc e kernel32 são ligados com `dart:ffi`
  (sem `stdlibc`, `ffi`, `win32`).
- Trace: `page.keyboard`, `page.mouse` e `page.touchscreen` viram ações,
  com snapshots antes e depois e o ponto do ponteiro.
- `playwright_test`: `channel` e `launchOptions`; `trace`, `video` e
  `screenshot` (`retainOnFailure`, `onlyOnFailure`...).

O que saiu em 2026-12-06:

- `playwright` 0.3.0 e `playwright_test` 0.4.0 (quebram): viewport padrão de
  1280x720 como o upstream (`viewport: null` desliga), opção `screen`,
  `DeviceDescriptor.screen`, e `tap()` sem `hasTouch` lança erro.
- Mundo utilitário nos três motores (`playwright_core` 0.1.8) e a opção
  `world` (`EvaluationWorld.main`/`utility`) em `evaluate`, `$eval`/`$$eval`,
  `JSHandle.evaluate`, `Locator.evaluate` e `evaluateAll`. A spec
  `page-evaluate-world` roda inteira, e a `page-leaks` conta os `WeakRef`
  nos dois mundos, como o upstream.
- `playwright_trace_viewer_ui` 0.1.1: o servidor do `show-trace` não cai mais
  no macOS quando o navegador fecha uma conexão logo depois de abrir (EINVAL
  no `setOption(tcpNoDelay)` do `HttpServer`).

O que saiu em 2026-12-03:

- `playwright_core` 0.1.2: o favicon fica fora dos eventos de rede e é
  abortado com interceptação ligada, como no upstream
  (`frames.ts#requestStarted`). Era a terceira requisição do teste
  intermitente do Firefox no COOP depois de redirecionamento.
- `playwright` 0.1.2: `Keyboard`, `Mouse` e `Touchscreen` exportados.
- `playwright` 0.2.0 (quebra): o `TimeoutException` exportado é o do
  `dart:async`; o erro de timeout do Playwright é `PlaywrightTimeoutException`,
  que o implementa. Importar os dois juntos não exige mais `hide`.
- `playwright` 0.2.1 e `playwright_core` 0.1.4: o interceptador de alvo do
  clique (`setupHitTargetInterceptor`), `install-deps` e
  `install --with-deps` no Linux, e o WebKit do macOS 14 na r2251.
- `playwright` 0.2.2 e `playwright_core` 0.1.5: os 16 specs de rede do
  upstream portados (cerca de 900 casos nos três motores). A rota passa a
  carregar o mesmo `Request` dos eventos de rede (o Chromium casa
  `Fetch.requestPaused` com `Network.requestWillBeSent`, como o upstream), o
  `networkidle` é o do upstream nos três motores (antes não existia no
  Firefox nem no WebKit), `route(times:)`, `unroute(handler)` e as regras do
  `Route` do upstream (`already handled`, headers proibidos, CORS no
  `fulfill`, `statusText`). Na mesma versão, os 10 specs de navegação e
  espera: `click`/`press` esperam a navegação que disparam
  (`waitForSignalsCreatedBy`), `waitForNavigation(url:)`,
  `waitForURL(waitUntil:)`, `waitForEvent` devolvendo os objetos públicos,
  o prefixo com o nome da chamada nas mensagens de erro (`page.goto: `), a
  página do WebKit entregue só depois do primeiro commit real e os contextos
  reaproveitados do Firefox. `playwright_protocol` 0.1.2: `message` mutável.

Este arquivo lista o que ficou em aberto e a ordem em que vale atacar. O
detalhe da paridade com o upstream continua em
[11_RELATORIO_GAPS_PLAYWRIGHT_ORIGINAL.md](11_RELATORIO_GAPS_PLAYWRIGHT_ORIGINAL.md).

Regra de publicação: só publicar no pub.dev depois que o CI do GitHub
(Linux, macOS e Windows) estiver verde no commit que vai sair.

## Próximos passos

1. **Portar os specs de `tests/page` que faltam.** Os de rede e os de
   navegação e espera estão portados; segue o restante (`page-basic`,
   `page-evaluate-*`, `page-add-init-script`, `page-expose-function`,
   `page-dialog`, `page-screenshot`, `jshandle-*`, `expect-*`...). Os casos
   que ainda falham estão marcados `skip: 'BUG: ...'` nos arquivos
   portados. Rede:
   - cabeçalhos crus e repetidos (`Network.requestWillBeSentExtraInfo`/
     `responseReceivedExtraInfo` no Chromium; `rawHeaders` como lista);
   - `sizes()` (tamanho dos cabeçalhos; corpo no Chromium; redirect);
   - `fromServiceWorker()` no Firefox e no WebKit;
   - `route.fetch`: timeout, `postData` num GET, caixa dos cabeçalhos;
   - `requestfailed` da navegação abortada chega depois do erro do `goto`
     no Firefox e no WebKit; glob com host IDN.
2. **Operações internas no mundo utilitário** (ver abaixo). O mundo já
   existe nos três motores, mas só o `evaluate` com `world: utility` o usa.
   Levar para lá o `querySelector`, as ações, `setContent`/`content()` e as
   esperas exige que o script injetado e os registros de handles
   (`__pwDartHandles`, `__pwDartSlots`) vivam nos dois mundos, com adoção de
   elementos entre eles. Melhoria futura: só vale a pena quando um caso real
   pedir (uma página que mexe nos próprios globais e quebra uma ação), ou
   quando uma spec portada depender disso.

## Diferenças de comportamento em relação ao upstream

- **`evaluate` com `null` como argumento inteiro:** a função recebe
  `undefined`, não `null`.
  - O Dart não diferencia "não passou argumento" de "passou `null`".
  - Para passar o `undefined` do JavaScript dentro de um argumento, existe a
    constante `undefined`.
- **Screenshot WebP no WebKit do macOS:** é sempre sem perdas. O upstream
  comprime com perdas quando a qualidade é menor que 100.
- **Operações internas no mundo principal:** o port tem o mundo utilitário
  desde a `playwright_core` 0.1.8, mas as operações internas continuam no
  mundo principal da página.
  - O upstream roda no mundo utilitário o `querySelector`, as ações, o
    `setContent`, o `content()` e as esperas; o port roda tudo isso no
    principal. Só o `evaluate` com `world: EvaluationWorld.utility` usa o
    mundo isolado.
  - Uma página que mexe nos próprios globais (por exemplo, troca
    `Element.prototype.getAttribute`) pode interferir nessas chamadas, e o
    upstream fica protegido disso.

## Fora do escopo por enquanto

Estes itens estão na tabela "What is missing" do README do `playwright`:

| Item | Motivo |
| --- | --- |
| `BrowserType.launchServer`, `connect`, `run-server` | Exigem o protocolo cliente/servidor do upstream |
| Inspector e `page.pause()` | O `codegen` roda no terminal |
| Android, Electron, WebView e BiDi | Cada um é um motor novo |
| WebAuthn (`context.credentials`) e certificados de cliente | Exigem a mesma camada de servidor |
| `ConsoleMessage.args()` | Os motores teriam de manter vivo o objeto de cada argumento |

## Já resolvido (referência rápida)

- **Viewport padrão de 1280x720:** desde a `playwright` 0.3.0, como o
  upstream; `viewport: null` desliga. No WebKit headless do Ubuntu 22.04 e do
  Debian 12, a troca de viewport espera 500 ms, como o `_updateViewport` do
  upstream.
- **Mundo utilitário:** desde a `playwright_core` 0.1.8 nos três motores
  (Chromium `Page.createIsolatedWorld`, Firefox init script com `worldName`,
  WebKit `Page.createUserWorld`), com adoção de elementos entre os mundos.

- **Interceptador de alvo do clique:** desde a 0.2.1 o clique é conferido no
  próprio evento, e o teste `should not wait with noAutoWaiting 2` roda nas
  três engines.
- **`install-deps`:** desde a 0.2.1, sem Node.
- **WebKit no macOS 14:** desde a `playwright_core` 0.1.4, na r2251 pelo
  `revisionOverrides`.

- **Travamento do WebKit no Linux:**
  - Era um defeito do build r2333: o compositor copiava um quadro de 1280x720
    para um buffer de 800x600 no caminho de renderização por software do Mesa.
  - Foi resolvido atualizando para o r2364, como fez o upstream
    (microsoft/playwright#42637).
  - Antes, o laço de estresse no CI travava centenas de vezes a cada 750
    iterações. Depois, foram 0 travamentos em 3.000 iterações.
  - A sonda usada na investigação (ftrace, core dumps e gdb no runner do
    Ubuntu) está no commit `0e8efdb`, que era a ponta da branch de depuração,
    já apagada.
- **Download por distribuição:** desde a 0.1.1, o Firefox e o WebKit do Linux
  são baixados conforme a distribuição da máquina.
