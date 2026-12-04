# Roadmap

Última atualização: 2026-12-03. Versões no pub.dev: `playwright` 0.2.2 e
`playwright_test` 0.2.0; `playwright_core` 0.1.5; `playwright_protocol`,
`playwright_mcp` e `playwright_trace_viewer` 0.1.1; `playwright_isomorphic` e
`playwright_trace_viewer_ui` 0.1.0.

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
  `waitForURL(waitUntil:)` e `waitForEvent` devolvendo os objetos públicos.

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
   portados. Navegação:
   - WebKit: o popup é entregue antes do primeiro commit fora do
     `about:blank` inicial (falta o `_firstNonInitialNavigationCommitted` do
     `wkPage.ts`);
   - Firefox: depois do `reload` que cancela um POST pendente, o script
     injetado some do novo documento;
   - Chromium: clique no meio de uma navegação que aborta trava;
   - as mensagens de erro não levam o prefixo com o nome da API
     (`page.goto: `).

   Rede:
   - cabeçalhos crus e repetidos (`Network.requestWillBeSentExtraInfo`/
     `responseReceivedExtraInfo` no Chromium; `rawHeaders` como lista);
   - `sizes()` (tamanho dos cabeçalhos; corpo no Chromium; redirect);
   - `fromServiceWorker()` no Firefox e no WebKit;
   - `route.fetch`: timeout, `postData` num GET, caixa dos cabeçalhos;
   - `requestfailed` da navegação abortada chega depois do erro do `goto`
     no Firefox e no WebKit; glob com host IDN.
2. **Viewport padrão de 1280x720**, como o upstream (ver abaixo). Muda
   comportamento: vai numa versão que quebra, com nota no CHANGELOG.
3. **Mundo utilitário** (ver abaixo).

## Diferenças de comportamento em relação ao upstream

- **Viewport padrão:** o `newContext()` do port não tem viewport padrão. O do
  upstream usa 1280x720.
  - Vários testes portados contornam isso definindo o viewport na mão.
  - Isso tem relação com o travamento do WebKit no Linux, corrigido na 0.1.1:
    o build antigo travava justamente com viewports diferentes de 1280x720.
  - Igualar o padrão ao upstream é uma mudança de comportamento. Precisa de
    nota no CHANGELOG.
- **`evaluate` com `null` como argumento inteiro:** a função recebe
  `undefined`, não `null`.
  - O Dart não diferencia "não passou argumento" de "passou `null`".
  - Para passar o `undefined` do JavaScript dentro de um argumento, existe a
    constante `undefined`.
- **Screenshot WebP no WebKit do macOS:** é sempre sem perdas. O upstream
  comprime com perdas quando a qualidade é menor que 100.
- **Mundo utilitário:** o port não tem um contexto de execução separado.
  - O `setContent` e o `content()` rodam no mundo principal da página.
  - Uma página que mexe nos próprios globais pode interferir nessas chamadas,
    e o upstream fica protegido disso.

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
