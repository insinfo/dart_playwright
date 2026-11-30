# Roadmap

Última atualização: 2026-11-30, depois da publicação da 0.1.1 de `playwright`
e `playwright_core` (os outros seis pacotes estão na 0.1.0).

Este arquivo lista o que ficou em aberto e a ordem em que vale atacar. O
detalhe da paridade com o upstream continua em
[11_RELATORIO_GAPS_PLAYWRIGHT_ORIGINAL.md](11_RELATORIO_GAPS_PLAYWRIGHT_ORIGINAL.md).

Regra de publicação: só publicar no pub.dev depois que o CI do GitHub
(Linux, macOS e Windows) estiver verde no commit que vai sair.

## Próxima versão (0.1.2)

### WebKit não baixa no macOS 14

**Sintoma:** `dart run playwright install webkit` falha no macOS 14. O CDN não
tem `webkit-mac-14` para a revisão atual (r2364), nem tinha para a anterior
(r2333).

**Como o upstream resolve:** o `browsers.json` dele fixa uma revisão mais
antiga só para o macOS 14:

```json
"revisionOverrides": {
  "mac14": "2251",
  "mac14-arm64": "2251"
}
```

**O que falta no port:**

- O `BrowserDescriptor` já lê `revisionOverrides` e tem `effectiveRevision`
  ([browser_descriptor.dart](../packages/playwright_core/lib/src/registry/browser_descriptor.dart)),
  mas o registry passa a plataforma no formato `mac-arm64`/`mac-x64`. A chave
  do upstream inclui a versão do sistema (`mac14`, `mac14-arm64`), então a
  sobreposição nunca casa.
- O `browsers.json` embutido no `playwright_core` precisa trazer a entrada
  `revisionOverrides` do WebKit, como o do upstream.
- O nome do zip do macOS já é escolhido pela versão do sistema
  (`webkitMacBuild` em
  [registry.dart](../packages/playwright_core/lib/src/registry/registry.dart)),
  e a pasta de instalação (`webkit-<revisão>`) passa a usar a revisão
  sobreposta.

**Pronto quando:**

- No macOS 14 o install baixa `webkit-mac-14` da r2251.
- Um teste de unidade do registry cobre a escolha da revisão por versão do
  macOS (14 fica na 2251; 15 e 26 ficam na revisão principal), sem rede.
- O ideal é confirmar numa máquina ou VM com macOS 14; o CI usa macOS 15.

### Teste intermitente do Firefox: COOP depois de redirecionamento

**Teste:** `page-goto.spec.ts [firefox] should work with
Cross-Origin-Opener-Policy after redirect`, em
[page_goto_spec_test.dart](../packages/playwright/test/integration/upstream/page_goto_spec_test.dart).

**O que aconteceu:** falhou uma vez na suíte completa no Mac, sob carga, no
commit `56fffea`. O teste espera dois ciclos `request`, `response` e
`requestfinished`: o do redirecionamento e o da página final. Vieram três.

**Ainda não reproduzido:**

- 5 de 5 verde rodando só esse teste;
- 6 de 6 verde rodando todos os testes de navegação do Firefox, com registro
  de cada requisição;
- verde no CI nos três sistemas.

**Suspeitas a confirmar:**

1. uma requisição extra do próprio Firefox, como a do `favicon.ico`;
2. uma requisição atrasada do teste anterior, se a página for reaproveitada
   entre os testes do grupo.

**Próximo passo:**

- Fazer o teste mostrar a URL, o tipo e o frame de cada requisição quando
  falhar, para que a próxima ocorrência já diga qual é a terceira.
- Depois disso:
  - se for o favicon, comparar com as preferências do Firefox que o upstream
    usa ao lançar o navegador;
  - se vier do teste anterior, isolar a página por teste.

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

## Testes ainda pulados por limitação do port

A suíte tem cerca de 53 testes pulados no macOS e 69 no Windows. A maior parte
são pulos que o próprio upstream faz por motor ou sistema. Os que dependem do
port:

- **`should not wait with noAutoWaiting 2`:** o port confere o alvo do clique
  antes de mover o mouse, então não vê um hover que tira o botão do lugar.
  - Para corrigir, é preciso portar o interceptador de alvo do clique do
    upstream (`setupHitTargetInterceptor`).
  - Está em
    [page_click_spec_test.dart](../packages/playwright/test/integration/upstream/page_click_spec_test.dart).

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
