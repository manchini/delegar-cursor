# Delegar ao Cursor CLI

Skill para o [Claude Code](https://docs.claude.com/en/docs/claude-code) e script PowerShell que despacham tarefas para o `cursor-agent` em modo headless.

O trabalho roda na **cota da Cursor**. A janela de 5h da Anthropic fica para orquestrar: recortar o brief, ler o sidecar de HANDOFF e decidir se aceita, retoma ou escala. O pai não implementa. Quando fala com o humano, credita o executor com `perfil:` e `modelo:` do sidecar.

**Portão de janela (1.6.1):** antes de despachar, o script lê a janela de 5h e os baldes semanais da Anthropic. Se a cota está para expirar sem uso (janela vira em ≤ 60 min, ou semana vira em ≤ 24 h, com sobra), o mesmo brief roda num worker `claude -p` (Sonnet/Haiku, ou Opus no perfil `critico` quando o balde semanal do Opus existe) em vez de ir ao Cursor. `lote` e `critico` sem balde Opus (plano Pro) ficam no Cursor. Sem leitura confiável, fica no Cursor. Requer o CLI `claude` logado (`claude auth login`); `-Janela` mostra a leitura, `-Executor cursor|claude` força um lado. Regra e limiares em `scripts/janela-claude.ps1`; detalhes no `SKILL.md`.

Versão da skill: **1.4.0**.

## Quando usar

- Análise de repo, varredura e comparação de docs
- Edição mecânica em lote (rename, boilerplate, aplicar spec pronta)
- Implementação que cabe num enunciado autocontido
- Plano de longa duração tocado entre sessões

Fica no Claude Code o que depende do contexto vivo da sessão, de decisão de arquitetura já discutida, ou de revisão do que vai para produção.

## Requisitos

- Windows + PowerShell 5.1+
- [Cursor CLI](https://cursor.com/docs/cli) autenticado (`agent status`)
- Claude Code, se for usar como orquestrador (skill em `~/.claude/skills/`)

Instalar o CLI, se faltar:

```powershell
irm 'https://cursor.com/install?win32=true' | iex
```

Binário esperado: `%LOCALAPPDATA%\cursor-agent\agent.cmd`.

## Instalação

```powershell
git clone https://github.com/manchini/delegar-cursor.git "$env:USERPROFILE\.claude\skills\delegar-cursor"
```

O Claude Code carrega a skill a partir de `SKILL.md`. O ponto de entrada é o script abaixo. Diagnóstico: `-Doctor`. Molde de brief: [`referencia/brief-template.md`](referencia/brief-template.md).

## Uso

```powershell
$d = "$env:USERPROFILE\.claude\skills\delegar-cursor\scripts\delegar-cursor.ps1"

# análise read-only no repo atual
& $d -Perfil analise -Tarefa "Compare os docs de arquitetura em docs/"

# implementação com brief versionado
& $d -Repo "C:\dev\projeto" -Perfil implementar -Arquivo .delegacao/briefs/fase-01.md -Rotulo fase01 -SoLog

# follow-up no mesmo worker (enunciado curto; não reenvie o brief)
& $d -Perfil implementar -Continuar -Rotulo fase01 -Tarefa "O HANDOFF pediu o teste de mapa. Só isso."

# volume mecânico com spec já decidida
& $d -Perfil lote -Tarefa "Renomeie X para Y em todos os módulos de src/"

# teto xhigh depois de high falhar — run novo, não -Continuar
& $d -Perfil implementar -Teto -Arquivo .delegacao/briefs/fase-01.md -Rotulo fase01-teto -SoLog

# diagnóstico (não despacha)
& $d -Doctor -Repo "C:\dev\projeto"

# acompanhar a resposta se formando no terminal (humano)
& $d -Perfil analise -AoVivo -Tarefa "Audite o mapa de tags"
```

Em despacho por agente, use `-SoLog` e **não** use `-AoVivo`. O stdout do script é só o caminho do sidecar `*.handoff.md`. O humano acompanha o `.live`:

```powershell
Get-Content -Wait <repo>\.delegacao\logs\<arquivo>.md.live
```

`-TimeoutMin` impõe teto de relógio (default por perfil; `0` desliga). `-Notificar` dispara toast/som no Windows ao terminar, sem escrever no stdout.

## Saída parcial (streaming)

O despacho roda com `stream-json --stream-partial-output`. Fragmentos de texto e chamadas de ferramenta vão ao vivo para `<log>.md.live`, que some quando o `.md` definitivo é gravado. Se sobrar um `.live`, o run foi interrompido (`-Doctor` acusa).

`-AoVivo` ecoa o stream no console (raciocínio em cinza, ferramentas em ciano). A trilha de ferramentas é o progresso real num run de escrita:

```text
Vou ler `sub/dados.txt` e gerar `sub/dados_ord.txt` ordenado.

  > read sub/dados.txt
  > edit sub/dados_ord.txt
Criei `sub/dados_ord.txt` com as linhas de Z para A.
```

`-AoVivo` é opt-in de propósito. Quando quem despacha é um agente, o console vira contexto: o NDJSON amplifica o texto em ~50x (medido: 21.375 bytes de eventos para 403 bytes de resposta), e a saída de uma ferramenta só chega ao agente quando o processo termina. O par que funciona: o agente despacha sem `-AoVivo`, o humano acompanha o `.live`, o agente lê o sidecar.

## Perfis e cota

A cota da Cursor não é uniforme:

| Pool | Modelos | Uso |
|---|---|---|
| **abrangente** | `composer-2.5`, `cursor-grok-4.6-high`, `cursor-grok-4.6-xhigh`, `grok-4.7-high/xhigh` (~2–2,5× tokens por tarefa; só via `-Modelo`, com aviso) | allowlist (o default) |
| **premium** | opus, Codex, GPT-5.x, Sonnet, Fable | cota paga; exige `-Premium` |

Preço por token no abrangente é o mesmo; tokens por tarefa sobem com o esforço. O default é **high**. `xhigh` é `-Teto` (run novo). Fast e `auto` são abortados. Modelo fora da allowlist é premium (falha segura).

| Perfil | Modelo | Pool | Acesso | Para quê |
|---|---|---|---|---|
| `varredura` | cursor-grok-4.6-high | abrangente | read-only | trivial e com pressa |
| `analise` | cursor-grok-4.6-high | abrangente | read-only | entender, comparar, auditar |
| `plano` | cursor-grok-4.6-high | abrangente | read-only | design e fases |
| `lote` | composer-2.5 | abrangente | escrita | volume mecânico |
| `implementar` | cursor-grok-4.6-high | abrangente | escrita | implementação com raciocínio |
| `critico` | claude-opus-5-thinking-high | premium | read-only | revisão de alto impacto |
| `debug` | gpt-5.3-codex-high | premium | escrita | bug que o abrangente não resolveu |

Não use `--mode plan` em `-p`: em headless ele não emite stdout. O perfil `plano` roda em `ask`.

Escalonamento: high primeiro; `-Continuar` no mesmo worker; `-Teto` (xhigh) é **run novo** depois de high falhar; premium é **run novo** com `-Premium`, só com OK do humano. O gatilho é evidência no sidecar, não palpite.

`varredura`, `analise` e `plano` usam o mesmo modelo e modo; só mudam o timeout e o nome do log.

## Handoff

Todo despacho injeta um preâmbulo: ler `CLAUDE.md` / `AGENTS.md` / `.cursorrules` da raiz, ler **só** o que o brief lista em Arquivos no escopo (glob/`**` no repo é `Bloqueios`), proibir `git add`/`commit`/`push` e servidor que não termina, rodar a verificação do brief no próprio run (shell recusado vira `BLOCKED`), e exigir:

```text
## HANDOFF
- Status: DONE | DONE_WITH_CONCERNS | BLOCKED | NEEDS_CONTEXT
- Feito:
- Arquivos tocados:
- Pendente:
- Proximo passo:
- Bloqueios:
## Verificacao
- <comando que o worker rodou → exit N, ou 'nenhum'>
```

Depois do run o script grava um sidecar `*.handoff.md` com esse bloco e, nos perfis de escrita, `git status --short` e `git diff --stat` medidos no checkout.

| Exit | Significado |
|---|---|
| 0 | HANDOFF presente, Bloqueios vazio/nenhum, CLI ok |
| 1 | CLI/run quebrou |
| 2 | o pai decide: HANDOFF ausente, Bloqueios, BLOCKED/NEEDS_CONTEXT, ou TIMEOUT |

`saida: 0` com `status: DONE_WITH_CONCERNS` não é aceite mudo: o pai lê `Pendente` no sidecar. Timeout em perfil de escrita: confira `git status` antes de `-Continuar`.

O pai lê o sidecar. O `.md` completo é trilha para o humano. Resumo ao humano credita `modelo:` / `perfil:` do frontmatter.

## Preparar um repo alvo

1. Autenticação: `agent status` (uma vez por máquina).
2. Permissões em `<repo>/.cursor/cli.json` — copie `referencia/cli-json-template.json` (Unix) ou `referencia/cli-json-template.windows.json` (Windows, sem `find.exe`). Sem isso, `lote`/`implementar` escrevem mas podem não se verificar.
3. `.delegacao/logs/` no `.gitignore`; `.delegacao/briefs/` versionado. Copie `referencia/gitignore-snippet`. Não ignore a pasta `.delegacao/` inteira.

`deny` tem precedência sobre `allow`. O CLI em `approvalMode: allowlist` só
roda o **primeiro token** listado: `.\scripts\build\build-delphi.ps1` não casa
com `Shell(msbuild*)` — precisa de `Shell(*build-delphi.ps1*)` (e, no Windows,
`Shell(powershell*)`). Sem isso o worker recusa o build e entrega
`DONE_WITH_CONCERNS`. Não use `--yolo` em repo com scripts de deploy. O worker
não fecha commit nem deixa processo no ar.

## Layout

```text
SKILL.md                 playbook do orquestrador (Claude Code)
scripts/delegar-cursor.ps1
scripts/handoff-parse.ps1
scripts/testes/handoff.tests.ps1
referencia/brief-template.md
referencia/cli-json-template.json
referencia/cli-json-template.windows.json
referencia/gitignore-snippet
```

Playbook do orquestrador (loop, tabela sidecar → ação, escada de escalonamento) está em [`SKILL.md`](SKILL.md).
