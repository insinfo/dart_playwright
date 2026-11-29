# 07 — API Pública do Pacote Playwright

## 1. Visão Geral

A API pública é o que o desenvolvedor Dart importa e usa. Deve ser **idiomática em Dart** enquanto mantém **compatibilidade conceitual** com a API oficial do Playwright.

---

## 2. Uso Principal

```dart
import 'package:playwright/playwright.dart';

void main() async {
  // Criar instância do Playwright
  final playwright = await Playwright.create();
  
  // Lançar navegador
  final browser = await playwright.chromium.launch(headless: true);
  
  // Criar contexto isolado
  final context = await browser.newContext(
    viewport: ViewportSize(width: 1280, height: 720),
    userAgent: 'Custom Agent',
  );
  
  // Criar página
  final page = await context.newPage();
  
  // Navegar
  await page.goto('https://example.com');
  
  // Locator (recomendado)
  final heading = page.locator('h1');
  await heading.click();
  final text = await heading.textContent();
  print('Heading: $text');
  
  // Screenshot
  final screenshot = await page.screenshot(
    type: ScreenshotType.png,
    fullPage: true,
  );
  await File('screenshot.png').writeAsBytes(screenshot);
  
  // Fechar
  await browser.close();
  await playwright.dispose();
}
```

---

## 3. Classes Principais

### 3.1. Playwright (Root)

```dart
/// Ponto de entrada principal do Playwright.
/// Fornece acesso aos BrowserTypes e gerencia o lifecycle.
class Playwright {
  /// BrowserType para Chromium (Chrome, Edge, etc.)
  BrowserType get chromium;
  
  /// BrowserType para Firefox
  BrowserType get firefox;
  
  /// BrowserType para WebKit (Safari)
  BrowserType get webkit;
  
  /// Selectors customizados
  Selectors get selectors;
  
  /// Criar instância do Playwright
  static Future<Playwright> create() async;
  
  /// Liberar recursos
  Future<void> dispose();
}
```

### 3.2. BrowserType

```dart
/// Representa um tipo de navegador (chromium, firefox, webkit).
/// Usado para lançar ou conectar a instâncias de navegador.
abstract class BrowserType {
  /// Nome do navegador
  String get name;
  
  /// Caminho do executável
  String? get executablePath;
  
  /// Lançar uma nova instância do navegador
  Future<Browser> launch({
    bool? headless,
    String? executablePath,
    List<String>? args,
    String? channel,
    bool? chromiumSandbox,
    String? downloadsPath,
    Map<String, String>? env,
    List<String>? ignoreDefaultArgs,
    String? proxy,
    int? slowMo,
    Duration? timeout,
    String? tracesDir,
  });
  
  /// Lançar navegador com contexto persistente
  Future<BrowserContext> launchPersistentContext(
    String userDataDir, {
    // ... todas as opções de launch + context
  });
  
  /// Conectar a navegador existente via CDP (somente Chromium)
  Future<Browser> connectOverCDP(
    String endpointURL, {
    Map<String, String>? headers,
    int? slowMo,
    Duration? timeout,
  });
}
```

### 3.3. Browser

```dart
/// Uma instância de navegador em execução.
abstract class Browser {
  /// Nome do navegador
  String get browserType;
  
  /// Versão do navegador
  String get version;
  
  /// Se está conectado
  bool get isConnected;
  
  /// Criar novo contexto de navegação isolado
  Future<BrowserContext> newContext({
    bool? acceptDownloads,
    String? baseURL,
    bool? bypassCSP,
    ColorScheme? colorScheme,
    double? deviceScaleFactor,
    Map<String, String>? extraHTTPHeaders,
    bool? forcedColors,
    Geolocation? geolocation,
    bool? hasTouch,
    HttpCredentials? httpCredentials,
    bool? ignoreHTTPSErrors,
    bool? isMobile,
    bool? javaScriptEnabled,
    Locale? locale,
    bool? offline,
    List<String>? permissions,
    ProxySettings? proxy,
    RecordHarOptions? recordHar,
    RecordVideoOptions? recordVideo,
    ReducedMotion? reducedMotion,
    ScreenSize? screen,
    ServiceWorkerPolicy? serviceWorkers,
    StorageState? storageState,
    String? timezoneId,
    String? userAgent,
    ViewportSize? viewport,
  });
  
  /// Criar nova página (atalho: cria contexto + página)
  Future<Page> newPage({/* mesmas opções de newContext */});
  
  /// Listar todos os contextos
  List<BrowserContext> get contexts;
  
  /// Fechar o navegador
  Future<void> close();
  
  /// Evento de desconexão
  Stream<void> get onDisconnected;
}
```

### 3.4. BrowserContext

```dart
/// Contexto de navegação isolado (equivalente a perfil/incógnito).
/// Páginas dentro do mesmo contexto compartilham cookies e storage.
abstract class BrowserContext {
  /// Browser dono deste contexto
  Browser get browser;
  
  /// Páginas abertas neste contexto
  List<Page> get pages;
  
  /// Criar nova página
  Future<Page> newPage();
  
  /// Fechar o contexto (e todas as páginas)
  Future<void> close();
  
  // === Cookies ===
  Future<List<Cookie>> cookies([List<String>? urls]);
  Future<void> addCookies(List<Cookie> cookies);
  Future<void> clearCookies({String? name, String? domain, String? path});
  
  // === Permissions ===
  Future<void> grantPermissions(List<String> permissions, {String? origin});
  Future<void> clearPermissions();
  
  // === Geolocation ===
  Future<void> setGeolocation(Geolocation? geolocation);
  
  // === Extra headers ===
  Future<void> setExtraHTTPHeaders(Map<String, String> headers);
  
  // === Offline ===
  Future<void> setOffline(bool offline);
  
  // === Network interception ===
  Future<void> route(dynamic url, RouteHandler handler);
  Future<void> routeFromHAR(String har, {HarOptions? options});
  Future<void> unroute(dynamic url, [RouteHandler? handler]);
  
  // === Storage State ===
  Future<StorageState> storageState({String? path});
  
  // === Tracing ===
  Tracing get tracing;
  
  // === Events ===
  Stream<Page> get onPage;
  Stream<void> get onClose;
  Stream<Request> get onRequest;
  Stream<Response> get onResponse;
  Stream<Request> get onRequestFailed;
  Stream<Request> get onRequestFinished;
}
```

### 3.5. Page

```dart
/// Uma página (tab) do navegador.
/// Principal interface de interação com o conteúdo web.
abstract class Page {
  /// URL atual
  String get url;
  
  /// Contexto dono desta página
  BrowserContext get context;
  
  /// Frame principal
  Frame get mainFrame;
  
  /// Todos os frames
  List<Frame> get frames;
  
  /// Keyboard
  Keyboard get keyboard;
  
  /// Mouse
  Mouse get mouse;
  
  /// Touchscreen
  Touchscreen get touchscreen;
  
  // === Navegação ===
  Future<Response?> goto(String url, {
    Duration? timeout,
    WaitUntil? waitUntil,
    String? referer,
  });
  Future<Response?> goBack({Duration? timeout, WaitUntil? waitUntil});
  Future<Response?> goForward({Duration? timeout, WaitUntil? waitUntil});
  Future<Response?> reload({Duration? timeout, WaitUntil? waitUntil});
  
  // === Conteúdo ===
  Future<String> title();
  Future<String> content();
  Future<void> setContent(String html, {Duration? timeout, WaitUntil? waitUntil});
  
  // === Locator (Recomendado) ===
  Locator locator(String selector, {LocatorOptions? options});
  Locator getByRole(AriaRole role, {String? name, bool? exact});
  Locator getByText(dynamic text, {bool? exact});
  Locator getByLabel(dynamic text, {bool? exact});
  Locator getByPlaceholder(dynamic text, {bool? exact});
  Locator getByAltText(dynamic text, {bool? exact});
  Locator getByTitle(dynamic text, {bool? exact});
  Locator getByTestId(dynamic testId);
  
  // === Ações (via selector — uso legado, prefira Locator) ===
  Future<void> click(String selector, {/* options */});
  Future<void> dblclick(String selector, {/* options */});
  Future<void> fill(String selector, String value, {/* options */});
  Future<void> type(String selector, String text, {/* options */});
  Future<void> press(String selector, String key, {/* options */});
  Future<void> check(String selector, {/* options */});
  Future<void> uncheck(String selector, {/* options */});
  Future<void> selectOption(String selector, dynamic values, {/* options */});
  Future<void> hover(String selector, {/* options */});
  Future<void> focus(String selector, {/* options */});
  Future<void> tap(String selector, {/* options */});
  
  // === Esperas ===
  Future<ElementHandle?> waitForSelector(String selector, {
    WaitForSelectorState? state,
    Duration? timeout,
    bool? strict,
  });
  Future<Response?> waitForNavigation({
    dynamic url,
    WaitUntil? waitUntil,
    Duration? timeout,
  });
  Future<void> waitForLoadState({LoadState? state, Duration? timeout});
  Future<void> waitForURL(dynamic url, {Duration? timeout, WaitUntil? waitUntil});
  Future<void> waitForTimeout(Duration timeout);
  Future<JSHandle> waitForFunction(String expression, {
    dynamic arg,
    Duration? timeout,
    PollingOption? polling,
  });
  
  // === JavaScript ===
  Future<dynamic> evaluate(String expression, {dynamic arg});
  Future<JSHandle> evaluateHandle(String expression, {dynamic arg});
  Future<void> addInitScript(String script);
  Future<void> addScriptTag({String? url, String? content, String? path, String? type});
  Future<void> addStyleTag({String? url, String? content, String? path});
  Future<ElementHandle> addElement(String tagName, {Map<String, String>? attributes});
  
  // === Screenshot / PDF ===
  Future<Uint8List> screenshot({
    ScreenshotType? type,
    int? quality,
    bool? fullPage,
    Rect? clip,
    bool? omitBackground,
    ScreenshotAnimations? animations,
    ScreenshotCaret? caret,
    ScreenshotScale? scale,
    Duration? timeout,
    String? path,
    String? mask,
    String? style,
  });
  Future<Uint8List> pdf({/* options */});
  
  // === Network ===
  Future<void> route(dynamic url, RouteHandler handler);
  Future<void> unroute(dynamic url, [RouteHandler? handler]);
  Future<void> setExtraHTTPHeaders(Map<String, String> headers);
  
  // === Viewport / Emulação ===
  ViewportSize? get viewportSize;
  Future<void> setViewportSize(ViewportSize size);
  Future<void> emulateMedia({MediaType? media, ColorScheme? colorScheme, ReducedMotion? reducedMotion, ForcedColors? forcedColors});
  
  // === Dialogs ===
  Stream<Dialog> get onDialog;
  
  // === Console ===
  Stream<ConsoleMessage> get onConsoleMessage;
  
  // === Downloads ===
  Stream<Download> get onDownload;
  
  // === File Chooser ===
  Stream<FileChooser> get onFileChooser;
  
  // === Page lifecycle ===
  Stream<void> get onLoad;
  Stream<void> get onDOMContentLoaded;
  Stream<void> get onClose;
  Stream<void> get onCrash;
  Stream<PageError> get onPageError;
  Stream<Request> get onRequest;
  Stream<Response> get onResponse;
  Stream<Request> get onRequestFailed;
  Stream<Request> get onRequestFinished;
  Stream<WebSocket> get onWebSocket;
  Stream<Worker> get onWorker;
  Stream<Popup> get onPopup;
  
  // === Fechar ===
  Future<void> close({bool? runBeforeUnload});
  bool get isClosed;
  
  // === Video ===
  Video? get video;
  
  // === Accessibility ===
  // Implementado com outra assinatura: o upstream 1.62 nao tem mais a classe
  // `Accessibility`, e a arvore e calculada na pagina pelo script injetado.
  Future<AccessibilitySnapshot> accessibilitySnapshot({bool interestingOnly});
  Future<String> ariaSnapshot();
}
```

### 3.6. Locator

```dart
/// Localizador de elementos — a forma recomendada de interagir com elementos.
/// Locators são sempre "auto-waiting" e "auto-retrying".
abstract class Locator {
  // === Refinamento ===
  Locator first;
  Locator last;
  Locator nth(int index);
  Locator filter({String? hasText, String? hasNotText, Locator? has, Locator? hasNot});
  Locator locator(String selector, {LocatorOptions? options});
  Locator getByRole(AriaRole role, {String? name, bool? exact});
  Locator getByText(dynamic text, {bool? exact});
  Locator getByLabel(dynamic text, {bool? exact});
  Locator getByPlaceholder(dynamic text, {bool? exact});
  Locator getByAltText(dynamic text, {bool? exact});
  Locator getByTitle(dynamic text, {bool? exact});
  Locator getByTestId(dynamic testId);
  Locator or(Locator locator);
  Locator and(Locator locator);
  
  // === Ações ===
  Future<void> click({/* options */});
  Future<void> dblclick({/* options */});
  Future<void> fill(String value, {/* options */});
  Future<void> type(String text, {/* options */});
  Future<void> press(String key, {/* options */});
  Future<void> check({/* options */});
  Future<void> uncheck({/* options */});
  Future<void> setChecked(bool checked, {/* options */});
  Future<void> selectOption(dynamic values, {/* options */});
  Future<void> hover({/* options */});
  Future<void> focus({/* options */});
  Future<void> tap({/* options */});
  Future<void> clear({/* options */});
  Future<void> setInputFiles(dynamic files, {/* options */});
  Future<void> dragTo(Locator target, {/* options */});
  Future<void> scrollIntoViewIfNeeded({/* options */});
  Future<void> highlight();
  
  // === Consultas ===
  Future<String?> textContent({Duration? timeout});
  Future<String> innerText({Duration? timeout});
  Future<String> innerHTML({Duration? timeout});
  Future<String?> getAttribute(String name, {Duration? timeout});
  Future<String> inputValue({Duration? timeout});
  Future<bool> isChecked({Duration? timeout});
  Future<bool> isDisabled({Duration? timeout});
  Future<bool> isEditable({Duration? timeout});
  Future<bool> isEnabled({Duration? timeout});
  Future<bool> isHidden({Duration? timeout});
  Future<bool> isVisible({Duration? timeout});
  Future<Rect> boundingBox({Duration? timeout});
  Future<int> count();
  Future<List<String>> allTextContents();
  Future<List<String>> allInnerTexts();
  Future<List<Locator>> all();
  
  // === Esperas ===
  Future<void> waitFor({
    WaitForSelectorState? state,
    Duration? timeout,
  });
  
  // === Screenshot ===
  Future<Uint8List> screenshot({/* options */});
  
  // === Evaluate ===
  Future<dynamic> evaluate(String expression, {dynamic arg});
  Future<JSHandle> evaluateHandle(String expression, {dynamic arg});
  Future<List<dynamic>> evaluateAll(String expression, {dynamic arg});
  
  // === Assertions (para testes) ===
  LocatorAssertions expect();
}
```

### 3.7. Frame

> **Estado atual (2026-09-13):** implementado. O código usa **métodos** onde
> este documento previa getters (`frame.url()`, `frame.name()`,
> `frame.parentFrame()`, `frame.childFrames()`, `frame.isDetached()`,
> `frame.page()`), para ficar igual ao upstream JS e evitar confundir um
> valor instantâneo com um estado ao vivo.

```dart
/// Um frame dentro de uma página (main frame ou iframe).
///
/// Cada frame tem o próprio contexto de execução JavaScript: `evaluate` e os
/// locators criados aqui rodam no documento do frame, não no da página.
abstract class Frame {
  String url();
  String name();
  Frame? parentFrame();
  List<Frame> childFrames();
  bool isDetached();
  Page page();

  /// O <iframe> dono deste frame, no documento do pai.
  Future<ElementHandle?> frameElement();

  // Navegação, conteúdo e avaliação por frame
  Future<Response?> goto(String url,
      {WaitUntilState? waitUntil, Duration? timeout, String? referer});
  Future<String> title();
  Future<String> content();
  Future<void> setContent(String html, {WaitUntilState? waitUntil, Duration? timeout});
  Future<dynamic> evaluate(String expression);
  Future<JSHandle> evaluateHandle(String expression);

  // Esperas
  Future<dynamic> waitForFunction(String expression, {Duration? timeout, Duration? polling});
  Future<void> waitForLoadState({WaitUntilState state, Duration? timeout});
  Future<Response?> waitForNavigation({WaitUntilState? waitUntil, Duration? timeout});
  Future<void> waitForURL(Pattern url, {Duration? timeout});
  Future<ElementHandle?> waitForSelector(String selector,
      {WaitForSelectorState state, Duration timeout, bool strict});

  // Locators e getBy*
  Locator locator(String selector,
      {Pattern? hasText, Pattern? hasNotText, Locator? has, Locator? hasNot});
  FrameLocator frameLocator(String selector);
  Locator getByRole(String role, {Pattern? name, bool exact, /* ... */});
  Locator getByText(Pattern text, {bool exact});
  // getByLabel, getByPlaceholder, getByAltText, getByTitle, getByTestId

  // Interações e estado por seletor, além do DOM antigo
  // (click, dblclick, hover, fill, press, type, focus, check, uncheck,
  //  selectOption, textContent, innerText, innerHTML, inputValue,
  //  getAttribute, isVisible, isHidden, isEnabled, isDisabled, isEditable,
  //  isChecked, querySelector, querySelectorAll, evalOnSelector,
  //  evalOnSelectorAll, dispatchEvent)
}
```

### 3.8. FrameLocator

```dart
/// Uma visão para dentro de um <iframe>, resolvida preguiçosamente como um
/// Locator: nada é resolvido até a ação, então o frame pode aparecer depois.
abstract class FrameLocator {
  /// O locator do próprio elemento <iframe>.
  Locator get owner;

  FrameLocator get first;
  FrameLocator get last;
  FrameLocator nth(int index);

  Locator locator(String selector,
      {Pattern? hasText, Pattern? hasNotText, Locator? has, Locator? hasNot});
  FrameLocator frameLocator(String selector);

  // getByRole, getByText, getByLabel, getByPlaceholder, getByAltText,
  // getByTitle, getByTestId
}
```

```dart
// Encadeamento através de frames aninhados
await page
    .frameLocator('#outer')
    .frameLocator('#inner')
    .getByRole('button', name: 'Enviar')
    .click();
```

### 3.9. Tracing

Grava um trace que o **visualizador oficial do Playwright abre**:
`npx playwright show-trace trace.zip`. Não há visualizador próprio neste
porte, e não deve haver: o valor de escrever o formato do upstream é
justamente poder usar o visualizador dele.

```dart
abstract class Tracing {
  Future<void> start({
    String? name,
    String? title,
    bool screenshots = false,
    bool actionScreenshots = false,
    bool snapshots = false,
    bool sources = false,
  });
  Future<void> startChunk({String? name, String? title});
  Future<String?> stopChunk({String? path});
  Future<String?> stop({String? path});
}
```

```dart
await context.tracing.start(snapshots: true, sources: true);
final page = await context.newPage();
await page.goto('https://exemplo.test/');
await page.getByRole('button', name: 'Entrar').click();
await context.tracing.stop(path: 'trace.zip');
```

O zip contém `trace.trace` (as ações e os eventos, um objeto JSON por
linha), `trace.network` (as entradas HAR), `resources/<sha1>.<ext>` (os
corpos das respostas e as folhas de estilo sobrescritas) e, com `sources`,
`src/<sha1-do-caminho>.dart`.

#### O que cada opção faz

| opção | efeito |
|---|---|
| `title` | o título que o visualizador mostra no topo |
| `snapshots` | o DOM de cada frame antes e depois de cada ação — é isto que faz o painel mostrar a página como ela estava |
| `sources` | a pilha Dart de cada ação, e os arquivos `.dart` que ela aponta dentro do arquivo, para a aba *Source* |
| `screenshots` | a tira de filme: os quadros do screencast da página, que o visualizador mostra na faixa do topo e ao arrastar o cursor pela linha do tempo |
| `actionScreenshots` | um PNG da página em cada fase da ação |
| `name` | o nome base dos arquivos dentro do diretório temporário |

#### Divergências conhecidas em relação ao upstream

- **`actionScreenshots` não existe no upstream.** É o
  `snapshots: { screen: true }` interno, que o test runner do upstream usa e
  a API pública dele não expõe. `screenshots` aqui é o mesmo do upstream: a
  tira de filme. Os quadros saem em JPEG, como no upstream, e o ffmpeg
  empacotado só decodifica mjpeg.
- **A tira de filme depende do screencast do motor.** O WebKit grava direto
  num arquivo e não entrega quadros; nesse caminho o resto do trace continua
  igual, só não há tira.
- **O streamer de snapshot é instalado na primeira captura de cada
  documento**, não antes dos scripts da página, porque `addInitScript`
  ainda não existe aqui. O que se perde é a interceptação do CSSOM naquele
  intervalo: uma folha de estilo editada por `insertRule`/`replaceSync`
  antes da primeira captura não é sobrescrita no snapshot. Folha servida
  pela rede não é afetada.
- **A captura tem prazo em vez de não travar.** Uma página parada num
  `alert()` perde o snapshot em cinco segundos em vez de segurar a ação.
- **A versão de formato emitida é a 9**, não a 10 de `traceV10.ts`: a 10 só
  existe na árvore não publicada do upstream e o visualizador mais novo que
  dá para instalar (1.63.0) recusa o que não conhece. As duas são
  equivalentes para tudo o que este gravador emite — o
  `_modernize_9_to_10` só reescreve o `stepId`, que nunca é emitido aqui.

#### Como conferir que abre

```
dart run packages/playwright/example/tracing_example.dart chromium
npx playwright show-trace <arquivo>
```

`tool/open_trace_in_viewer.dart` faz a conferência sem interação: sobe o
visualizador oficial em `--port`, abre-o com o Chromium deste porte e lê
de volta o que a interface renderizou.

---

---

## 4. Tipos e Enums

```dart
// === Viewport e Screen ===
class ViewportSize {
  final int width;
  final int height;
  const ViewportSize({required this.width, required this.height});
}

class ScreenSize {
  final int width;
  final int height;
  const ScreenSize({required this.width, required this.height});
}

// === Enums ===
enum WaitUntil { load, domContentLoaded, networkIdle, commit }
enum LoadState { load, domContentLoaded, networkIdle }
enum ScreenshotType { png, jpeg }
enum ColorScheme { light, dark, noPreference }
enum ReducedMotion { reduce, noPreference }
enum ForcedColors { active, none }
enum MediaType { screen, print }
enum MouseButton { left, right, middle }
enum WaitForSelectorState { attached, detached, visible, hidden }
enum ServiceWorkerPolicy { allow, block }

// === Network ===
class Cookie {
  final String name;
  final String value;
  final String domain;
  final String path;
  final double expires;
  final bool httpOnly;
  final bool secure;
  final SameSiteAttribute sameSite;
  // ...
}

class Geolocation {
  final double latitude;
  final double longitude;
  final double? accuracy;
  const Geolocation({required this.latitude, required this.longitude, this.accuracy});
}

class ProxySettings {
  final String server;
  final String? bypass;
  final String? username;
  final String? password;
  const ProxySettings({required this.server, this.bypass, this.username, this.password});
}

class HttpCredentials {
  final String username;
  final String password;
  final String? origin;
  const HttpCredentials({required this.username, required this.password, this.origin});
}

// === Handlers ===
typedef RouteHandler = Future<void> Function(Route route);
```

---

## 5. Padrões Idiomáticos Dart

### 5.1. Eventos como Streams (não callbacks)

```dart
// ❌ Padrão Node.js (não fazer)
page.on('load', () => print('loaded'));

// ✅ Padrão Dart (fazer assim)
page.onLoad.listen((_) => print('loaded'));

// ✅ Ou com await
await page.onLoad.first;
```

### 5.2. Options como named parameters (não Maps)

```dart
// ❌ Padrão Node.js (não fazer)
await page.goto('https://example.com', {'waitUntil': 'networkidle'});

// ✅ Padrão Dart (fazer assim)
await page.goto('https://example.com', waitUntil: WaitUntil.networkIdle);
```

### 5.3. Tipos fortes (não dynamic)

```dart
// ❌ Não fazer
Future<dynamic> evaluate(String expression);

// ✅ Fazer
Future<T> evaluate<T>(String expression, {dynamic arg});
```

### 5.4. Disposable pattern

```dart
// Suportar try-with-resources via extensão
final playwright = await Playwright.create();
try {
  // ...
} finally {
  await playwright.dispose();
}
```
