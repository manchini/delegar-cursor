# Brief para o worker

O pai escreve isto em `<repo>/.delegacao/briefs/<rotulo>.md` e despacha com
`-Arquivo`. O worker **nao ve** a sessao do Claude Code: o enunciado tem que
ser autocontido.

Nao repita o que o preambulo ja injeta (git, servidor que nao termina, formato
do HANDOFF). Duplicar instrucao incha o enunciado e o worker perde o sinal.

## Recorte

Um brief cabe quando tem no maximo ~5 passos, ~10 arquivos e **uma** camada
(ex. so `crates/` ou so `apps/client`). Se nao cabe, quebre em fases e
delegue so a fase 1.

Nao peca para mapear o repositorio. Liste os arquivos. Se passar de ~10
paths, quebre a fase. O worker so le o que estiver em Arquivos no escopo;
glob / `**` / busca no repo inteiro vira Bloqueios, nao exploracao.

## Secoes

### Objetivo

Uma frase. O que fica pronto ao final deste run, nao a visao do produto.

### Contexto do repo

Onde olhar. Caminhos, arquivos de convencao, decisoes ja tomadas. Nao cole
logs.

### Criterio de aceite

Lista objetiva. Cada item e verificavel por comando que **termina** (teste,
build, diff). Sem "ficar bom" / "seguir o padrao".

### Arquivos no escopo

Lista fechada. O que pode ler e o que pode mudar. Fora disto, nao tocar
e nao vasculhar o restante do repo.

### Como verificar

Comandos concretos, na ordem. O worker TEM que roda-los neste run. Shell
recusado → Status BLOCKED e o comando em Bloqueios — nao "fica para o humano".

### Nao faca

Fronteira negativa. Escopo alucinado quase nunca vem de falta de objetivo;
vem de falta disto. Exemplos tipicos:

- nao mexer em lockfile
- nao renomear API publica
- nao "corrigir" falha de teste que ja existia — reporte em Bloqueios
