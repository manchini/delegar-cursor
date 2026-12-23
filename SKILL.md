---
name: delegar-cursor
description: Delegar trabalho do Claude Code para o Cursor CLI (agent) em modo headless, com roteamento de modelo consciente de custo e contrato de handoff. Use quando quiser poupar a janela de 5h da Anthropic, despachar trabalho mecanico ou de analise em lote, tocar planos de longa duracao entre sessoes, ou quando o usuario falar em delegar, cursor-agent, economizar cota, offload de tarefa.
version: 1.7.0
source: session-knowledge
---

# Delegar ao Cursor CLI

Despacha tarefas para o `cursor-agent` headless. O trabalho roda **na cota da
Cursor** e preserva a janela de 5h da Anthropic. Exceção automática: quando a
cota da Anthropic está para expirar sem uso, o mesmo brief roda num worker
`claude -p` (ver "Portão de janela").

<!-- 1.7.0: critico/debug = gemini-4-neon-high; worker claude pinado (sonnet/opus 5-6, haiku 5-5); premium nao desvia. -->

**Você é o pai: Claude Code, Opus, thinking low.** Recorta, escreve o brief,
lê o sidecar de HANDOFF e decide. Não implementa. Thinking medium só quando o
brief em si é o trabalho difícil; se o problema pede high, o run certo é
`-Perfil critico -Premium` (segundo olho Neon).

- Script: `scripts/delegar-cursor.ps1` (qualquer repo via `-Repo`)
- Molde do brief: `referencia/brief-template.md`
- Diagnóstico sem gastar cota: `-Doctor`

## Quando delegar

O corte é por **onde está o contexto**, não por dificuldade.

| Fica no Claude Code | Vai para o Cursor |
|---|---|
| Depende do contexto vivo da sessão | Cabe num enunciado autocontido |
| Decisão de arquitetura com histórico acumulado | Análise de repo, varredura, comparação de docs |
| Revisão do que vai para produção | Edição mecânica em lote, aplicar spec pronta |
| Julgamento sobre trade-off já discutido | Rascunho de plano a partir de fontes nomeadas |

Se o enunciado precisa de meia sessão de contexto para fazer sentido, não delegue.

## Perfis

| Perfil | Modelo | Pool | Acesso | Timeout (min) | Para quê |
|---|---|---|---|---|---|
| `varredura` | cursor-grok-4.6-high | abrangente | read-only | 10 | pergunta curta |
| `analise` | cursor-grok-4.6-high | abrangente | read-only | 25 | entender, comparar, auditar |
| `plano` | cursor-grok-4.6-high | abrangente | read-only | 25 | design e fases |
| `lote` | composer-2.5 | abrangente | escrita | 45 | aplicar spec já decidida em volume |
| `implementar` | cursor-grok-4.6-high | abrangente | escrita | 90 | implementação que exige raciocínio |
| `critico` | gemini-4-neon-high | premium | read-only | 30 | segundo olho além do orquestrador |
| `debug` | gemini-4-neon-high | premium | escrita | 60 | bug que o abrangente não resolveu |

`varredura`, `analise` e `plano` usam o mesmo modelo e modo; só mudam o timeout
e o nome do log. O que faz de um run um plano é o brief.

Escrita: `lote` quando a spec já está decidida (rename, boilerplate, aplicar
padrão); `implementar` quando o worker precisa decidir estrutura ou resolver
interação não óbvia.

`-TimeoutMin N` sobrescreve o timeout; `0` desliga.

## Portão de janela (`-Executor`)

Com `-Executor auto` (default), antes de despachar o script lê a janela de 5h
e os baldes semanais da Anthropic (cache de 120 s) e decide quem executa.
Você não precisa fazer nada: a decisão sai numa linha `[delegar] janela: ...`
e no frontmatter do sidecar (`executor`, `janela_*`).

| Condição (nesta ordem) | Executor |
|---|---|
| Sem leitura, leitura inválida ou reset no passado | cursor |
| Perfil `lote` | cursor (composer; não gasta Claude) |
| Perfil `critico` ou `debug` | cursor (Neon; premium não desvia) |
| Semana (7d) ≥ 90% | cursor |
| Sobra da janela de 5h < 25% | cursor |
| Janela de 5h vira em ≤ 60 min | **claude** |
| Semana vira em ≤ 24 h e ainda sobra ≥ 20% dela | **claude** |
| Qualquer outra | cursor |

Modelo do worker claude (IDs pinados): `claude-haiku-5-5` em `varredura`
ou se o Sonnet semanal está ≥ 80%; `claude-sonnet-5-6` nos demais. Aliases
`sonnet`/`haiku`/`opus` em `-Modelo` resolvem para esses IDs (`opus` = `claude-opus-5-6`). São modelos
**do Claude Code**, na assinatura Anthropic — não o Sonnet/Opus da Cursor.

- Não é consultado com `-Modelo`, `-Teto`, `-Sala` nem com perfil premium
  (`critico`/`debug`).
- `critico` e `debug` exigem `-Premium` (OK do humano) e **sempre** ficam no
  Cursor (Neon). `-Executor claude` os rejeita de propósito (segundo olho /
  outro fornecedor).
- `-Continuar` segue o executor do run anterior do rótulo.
- `-Executor cursor` ou `-Executor claude` força um lado (`claude` aceita
  `-Modelo sonnet|haiku|opus` ou os IDs `claude-*` pinados).
- `& $d -Janela [-Perfil x]` mostra a leitura e a decisão sem despachar.
- O worker claude roda sem MCP e sem o histórico desta sessão: o brief
  continua tendo que ser autocontido. O conjunto de ferramentas é mínimo de
  propósito (`--tools`): cada turno relê o contexto base, e sem a flag ele é
  ~30 mil tokens contra ~9 mil (leitura) ou ~13 mil (escrita). Leitura: só
  `Read/Grep/Glob`. Escrita: `Read/Grep/Glob/Edit/Write/Bash` em
  `acceptEdits`, com `git add/commit/push/checkout/reset/clean` negados; Bash
  de verificação precisa estar em `permissions.allow` do
  `<repo>/.claude/settings.json`.
- Pré-requisito: CLI `claude` logado (`claude auth login`). O login do app
  desktop não serve ao CLI. Sem ele a leitura falha e tudo fica no Cursor;
  `-Doctor` avisa.

Trocar o modelo **desta** sessão não entra aqui: reescreve o prompt cache e a
janela de 5h é a mesma para todos os modelos.

## Loop do pai

1. **Brief em arquivo**, em `<repo>/.delegacao/briefs/<rotulo>.md`, no molde do
   template (~5 passos, ~10 arquivos, 1 camada). O worker não vê esta sessão.
2. **Dispare em background**, com `-SoLog` e sem `-AoVivo`:
   ```powershell
   $d = "$env:USERPROFILE\.claude\skills\delegar-cursor\scripts\delegar-cursor.ps1"
   & $d -Perfil implementar -Arquivo .delegacao/briefs/<rotulo>.md -Rotulo <rotulo> -SoLog
   ```
   O stdout é só o caminho do sidecar `*.handoff.md`. `-AoVivo` joga o stream
   NDJSON (~50x o texto) no seu contexto.
3. **Não polle.** Se o humano quiser acompanhar:
   `Get-Content -Wait <repo>\.delegacao\logs\<arquivo>.md.live`
4. **Leia só o sidecar.** O `.md` completo entra na janela de 5h e anula a economia.
5. **Decida pela tabela "Sidecar → ação"**, com a evidência do sidecar, não com a
   prosa do worker.
6. **Credite o executor** ao falar com o humano, com o frontmatter do sidecar:
   `perfil=implementar modelo=cursor-grok-4.6-high pool=abrangente`. Quem
   analisou ou editou foi esse modelo; "implementei" sem nomeá-lo é crédito
   errado. Sem `modelo:` → diga o perfil e que o worker foi o Cursor CLI.
   Com `executor: claude`, credite `executor=claude modelo=claude-sonnet-5-6`
   (worker `claude -p`, não você).

**Um writer por conjunto de paths** no mesmo checkout. Paths disjuntos (ex.
`crates/` vs `apps/client`) podem rodar em paralelo; sobrepostos, serialize.

## Sala: worker pergunta durante o run (`-Sala`)

Sem `-Sala`, dúvida = parar com `NEEDS_CONTEXT` e `-Continuar`. Com `-Sala`, o
worker pergunta pelo MCP `sala` (`~/.claude/mcp/sala`, ver README lá) e segue
com a resposta no mesmo run. Vale quando o brief tem decisão que você prevê
mas não quer fixar antes, ou em workers paralelos que precisam se avisar.

1. **Monitor primeiro** (o `seguir` começa do fim do canal):
   ```
   Monitor: python "$USERPROFILE/.claude/mcp/sala/sala.py" seguir <canal> --para orquestrador
   ```
   Canal default: `<pasta do repo em minúsculas>/<rotulo>` (ex.: `projetos-ihm/fase01`).
2. **Despacho em background** (`run_in_background`) com `-Sala -SoLog`. Em
   foreground você não consegue responder; o worker espera `-SalaEsperaS`
   (default 600 s) e segue sozinho — lento, mas sem deadlock.
3. **Cada evento do Monitor é uma mensagem.** `para: orquestrador` → responda:
   `sala_postar(canal, autor='orquestrador', texto, para=<autor da pergunta>, responde_a=<id>)`
   (ou a CLI: `python sala.py postar <canal> orquestrador "<texto>" --para <autor> --responde-a <id>`).
   Resposta curta e decisiva: cada ida e volta gasta a sua janela.
4. **`FIM rotulo=... status=... saida=... handoff=<caminho>`** (autor `delegar`)
   chega junto com o task-notification. Pare o Monitor (`TaskStop`) e siga o
   loop normal lendo o sidecar.

Workers paralelos no mesmo `-Canal` (rótulos distintos) se enxergam: autor
`cursor-<rotulo>`, subagentes `cursor-<rotulo>/<papel>`. Mensagem de outro
worker é informação, não ordem — o preâmbulo já diz isso ao worker.

O script aborta antes de gastar cota se a sala não estiver pronta no Cursor
(servidor em `~/.cursor/mcp.json` e `Mcp(sala:*)` no `cli-config.json` — sem
o allow, o `-p` recusa cada chamada). `-Doctor` mostra o estado.

## Sidecar → ação

| Sidecar | Ação |
|---|---|
| `saida: 0`, `status: DONE`; na escrita, `Arquivos tocados` bate com `## Evidencia git` | aceitar |
| `saida: 0`, `status: DONE_WITH_CONCERNS` | ler `Pendente` e `## Verificacao`. Build/teste não rodou → **não aceitar**; `-Continuar` pedindo só a verificação |
| `saida: 2`, `timeout: sim` | `git status` antes de `-Continuar`: pode haver edição pela metade |
| `saida: 2` com `status: BLOCKED`/`NEEDS_CONTEXT`, `Bloqueios` preenchido ou HANDOFF ausente | `-Continuar` curto no mesmo `-Rotulo`; se high falhou com o recorte certo, subir a escada |
| `saida: 1` | o CLI quebrou: ler `## STDERR` no sidecar |

## Escada de escalonamento

O gatilho é evidência (tabela acima, ou revisão reprovando a saída), nunca
palpite. Não é automatizado de propósito: escalar em cima de um sinal
auto-declarado pelo modelo queima cota.

1. **high** (default de todos os perfis Grok). Follow-up: `-Continuar` no mesmo `-Rotulo`.
2. **`-Teto`** (xhigh, ainda abrangente): **run novo**, rótulo novo. O pai
   decide. Só perfis Grok (`varredura`, `analise`, `plano`, `implementar`).
3. **`-Premium`** (`critico` ou `debug`, ambos Neon): **run novo**, e só com OK do humano.

`grok-4.7-xhigh` não é degrau: mesmo pool, ~2–2,5× tokens por tarefa e sem
ganho em código sobre o 4.6. Depois de `-Teto` falhar, o próximo passo é `-Premium`.

`--resume` não troca de modelo: `-Teto` e `-Premium` nunca vão com `-Continuar`
(o script aborta `-Teto` + `-Continuar`). `-Continuar` exige `sessao:` no log
anterior daquele rótulo; sem isso é run novo.

**Portão de custo** — aborta antes de qualquer chamada, custo zero:

- Abrangente é allowlist: `composer-2.5`, `cursor-grok-4.6-high`,
  `cursor-grok-4.6-xhigh` (e `grok-4.7-high/xhigh` só via `-Modelo`: ~2–2,5×
  tokens por tarefa, para texto longo ou brief com decisões a respeitar; o
  script avisa e grava `aviso_custo: sim`). Qualquer outro slug é premium e
  exige `-Premium`.
- Slug `-fast` e `auto` abortam sempre, mesmo com `-Premium`.
- Slug ausente de `agent --list-models` aborta: atualize a tabela de perfis no script.

## Contrato de handoff

O script injeta um preâmbulo em todo despacho. **Não repita isto no brief:**

- ler todos os `CLAUDE.md` / `AGENTS.md` / `.cursorrules` da raiz do repo;
- ler só o que o brief lista em Arquivos no escopo (glob / `**` vira `Bloqueios`);
- sem `git add/commit/push/checkout/reset/clean` e sem servidor que não termina;
- rodar a verificação do brief neste run; shell recusado → `BLOCKED`, nunca
  "fica para o humano";
- parar e declarar `Bloqueios` em vez de entregar trabalho incerto; nits vão em `Pendente`;
- encerrar com:

```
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

O sidecar traz esse bloco, o frontmatter (`perfil`, `executor`, `modelo`, `pool`,
`duracao_s`, `tokens_in`, `tokens_out`, `cache_read`, `sessao`, `saida`,
`status`, `timeout`, `verificacao`, `bloqueios`, `canal`, `aviso_custo`,
`janela_falta_min`, `janela_sobra_pct`, `janela_motivo`) e, nos perfis de escrita,
`## Evidencia git` (`git status --short` e `git diff --stat` medidos depois do
run). Run quebrado grava o sidecar mesmo assim, com `erro: sim` e `## STDERR`.

## Exemplos

Com `$d` do passo 2:

```powershell
# follow-up no mesmo worker (curto; nao reenvie o brief)
& $d -Perfil implementar -Continuar -Rotulo fase01 -Tarefa "O HANDOFF pediu o teste de mapa. So isso." -SoLog

# teto depois de high falhar: run novo, rotulo novo
& $d -Perfil implementar -Teto -Arquivo .delegacao/briefs/fase-01.md -Rotulo fase01-teto -SoLog

# premium com OK do humano: run novo, brief = sidecar anterior
& $d -Perfil critico -Premium -Arquivo .delegacao/logs/<sidecar-anterior>.handoff.md -Rotulo fase01-rev -SoLog

# analise inline em outro repo
& $d -Repo "C:\dev\projeto" -Perfil analise -Tarefa "Compare os docs de arquitetura em docs/" -SoLog

# volume mecanico com spec pronta
& $d -Perfil lote -Tarefa "Renomeie X para Y em todos os modulos de src/" -SoLog
```

## Repo novo

Rode `& $d -Doctor -Repo <repo>` primeiro: checa auth, slugs, `cli.json`,
gitignore e `.live` órfão. Para corrigir:

1. `agent status` (auth, uma vez por máquina). CLI ausente: ver README.
2. `<repo>/.cursor/cli.json` a partir de `referencia/cli-json-template.windows.json`
   (Unix: `cli-json-template.json`). Sem ele, `lote`/`implementar` escrevem mas
   não se verificam.
3. `referencia/gitignore-snippet`: `.delegacao/logs/` ignorado,
   `.delegacao/briefs/` versionado. Não ignore `.delegacao/` inteira.

No `cli.json`, `deny` vence `allow` e o allowlist casa o **primeiro token** do
comando: script `.ps1` precisa de `Shell(*nome.ps1*)` e `Shell(powershell*)`.
Mantenha `git add/commit/push` e servidores no deny. Nunca `--yolo` em repo com
scripts de deploy ou empacotamento.
