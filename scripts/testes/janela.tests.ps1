# Matriz do portao de janela. Sem Pester, sem rede, sem cota.
# powershell -NoProfile -File scripts/testes/janela.tests.ps1

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path (Split-Path $here -Parent) 'janela-claude.ps1')

$script:passou = 0
$script:falhou = 0

function Ok([string] $nome) {
    $script:passou++
    Write-Host "OK  $nome" -ForegroundColor Green
}

function Falha([string] $nome, $obtido, $esperado) {
    $script:falhou++
    Write-Host "FAIL $nome" -ForegroundColor Red
    Write-Host "     obtido=$obtido esperado=$esperado" -ForegroundColor DarkRed
}

function Assert-Eq($obtido, $esperado, [string] $nome) {
    if ("$obtido" -eq "$esperado") { Ok $nome }
    else { Falha $nome $obtido $esperado }
}

$agora = [datetime]::new(2026, 11, 16, 12, 0, 0, [System.DateTimeKind]::Utc)

# Leitura sintetica: usado% na janela de 5h, minutos ate o reset, baldes semanais.
function Leitura([double] $usado, [double] $faltaMin, $semana = $null, $sonnet = $null, [double] $semanaFaltaH = 96) {
    return @{
        cinco_pct   = $usado
        cinco_reset = $agora.AddMinutes($faltaMin)
        semana_pct  = $semana
        semana_reset = $agora.AddHours($semanaFaltaH)
        sonnet_pct  = $sonnet
    }
}

function Decide($leitura, [string] $perfil = 'analise') {
    return Resolve-ExecutorJanela -Leitura $leitura -Agora $agora -Perfil $perfil
}

# --- tabela da regra ----------------------------------------------------------

Assert-Eq (Decide $null).executor 'cursor' 'sem leitura -> cursor'
Assert-Eq (Decide $null).motivo 'sem leitura' 'sem leitura: motivo'
Assert-Eq (Decide (Leitura 10 -5)).executor 'cursor' 'resets_at no passado -> cursor'
Assert-Eq (Decide (Leitura 10 0)).executor 'cursor' 'resets_at agora -> cursor'
Assert-Eq (Decide (Leitura 40 30 95)).executor 'cursor' 'semana alta vence janela no fim'
Assert-Eq (Decide (Leitura 40 30)).executor 'claude' 'janela no fim com sobra -> claude'
Assert-Eq (Decide (Leitura 40 200)).executor 'cursor' 'janela longe do fim -> cursor'
Assert-Eq (Decide (Leitura 90 30)).executor 'cursor' 'pouca sobra -> cursor'
Assert-Eq (Decide (Leitura 100 30)).executor 'cursor' 'janela esgotada -> cursor'

# --- bordas dos limiares ------------------------------------------------------

Assert-Eq (Decide (Leitura 40 60)).executor 'claude' 'falta = 60 min entra'
Assert-Eq (Decide (Leitura 40 60.5)).executor 'cursor' 'falta 60,5 min nao entra'
Assert-Eq (Decide (Leitura 75 30)).executor 'claude' 'sobra = 25% entra'
Assert-Eq (Decide (Leitura 75.5 30)).executor 'cursor' 'sobra 24,5% nao entra'
Assert-Eq (Decide (Leitura 40 30 89.9)).executor 'claude' 'semana 89,9% ainda passa'
Assert-Eq (Decide (Leitura 40 30 90)).executor 'cursor' 'semana = 90% barra'

# --- semana perto de virar ----------------------------------------------------

# O caso de 16/11: semana 66% a ~24h do reset, janela de 5h em 63% longe do fim.
Assert-Eq (Decide (Leitura 63 260 66 $null 24)).executor 'claude' 'semana vira em 24h com sobra -> claude'
Assert-Eq (Decide (Leitura 63 260 66 $null 24)).motivo 'semana vira em 24h com 34% de sobra' 'semana: motivo'
Assert-Eq (Decide (Leitura 63 260 66 $null 24.5)).executor 'cursor' 'semana a 24,5h nao entra'
Assert-Eq (Decide (Leitura 63 260 66 $null 96)).executor 'cursor' 'semana longe do reset -> cursor'
Assert-Eq (Decide (Leitura 63 260 80 $null 10)).executor 'claude' 'semana sobra = 20% entra'
Assert-Eq (Decide (Leitura 63 260 81 $null 10)).executor 'cursor' 'semana sobra 19% nao entra'
Assert-Eq (Decide (Leitura 80 260 66 $null 10)).executor 'cursor' 'semana no fim mas janela de 5h sem folga -> cursor'
Assert-Eq (Decide (Leitura 63 260 66 $null -1)).executor 'cursor' 'reset semanal no passado nao conta'
Assert-Eq (Decide (Leitura 63 260 66 85 10) 'implementar').modelo 'claude-haiku-5-5' 'semana no fim + sonnet semanal alto -> haiku 5.5'

# --- modelo -------------------------------------------------------------------

Assert-Eq (Decide (Leitura 40 30) 'analise').modelo 'claude-sonnet-5-5' 'analise -> sonnet 5.5'
Assert-Eq (Decide (Leitura 40 30) 'implementar').modelo 'claude-sonnet-5-5' 'implementar -> sonnet 5.5'
Assert-Eq (Decide (Leitura 40 30) 'lote').executor 'cursor' 'lote com sobra ainda fica no Cursor'
Assert-Eq (Decide (Leitura 40 30) 'lote').motivo 'lote fica no Cursor' 'lote: motivo'
Assert-Eq (Decide (Leitura 40 30) 'varredura').modelo 'claude-haiku-5-5' 'varredura -> haiku 5.5'
Assert-Eq (Decide (Leitura 40 30 50 80) 'implementar').modelo 'claude-haiku-5-5' 'sonnet semanal 80% -> haiku 5.5'
Assert-Eq (Decide (Leitura 40 30 50 79) 'implementar').modelo 'claude-sonnet-5-5' 'sonnet semanal 79% -> sonnet 5.5'
Assert-Eq (Decide (Leitura 40 200) 'lote').modelo '' 'cursor nao leva modelo claude'

# --- premium: critico/debug sempre no Cursor (Neon) ---------------------------

Assert-Eq (Decide (Leitura 40 30) 'critico').executor 'cursor' 'critico com janela no fim -> cursor'
Assert-Eq (Decide (Leitura 40 30) 'critico').motivo 'premium fica no Cursor' 'critico: motivo'
Assert-Eq (Decide (Leitura 40 30) 'debug').executor 'cursor' 'debug com janela no fim -> cursor'
Assert-Eq (Decide (Leitura 40 30) 'debug').motivo 'premium fica no Cursor' 'debug: motivo'
Assert-Eq (Decide (Leitura 40 200) 'critico').executor 'cursor' 'critico com janela longe do fim -> cursor'
Assert-Eq (Get-ModeloClaudePerfil 'critico') 'claude-sonnet-5-5' 'Get-ModeloClaudePerfil critico (nao opus; Resolve barra antes)'

# --- aliases -> IDs pinados 5.5 -----------------------------------------------

Assert-Eq (ConvertTo-ModeloClaude 'sonnet') 'claude-sonnet-5-5' 'alias sonnet -> 5.5'
Assert-Eq (ConvertTo-ModeloClaude 'haiku') 'claude-haiku-5-5' 'alias haiku -> 5.5'
Assert-Eq (ConvertTo-ModeloClaude 'opus') 'claude-opus-5-5' 'alias opus -> 5.5'
Assert-Eq (ConvertTo-ModeloClaude 'claude-sonnet-5-5') 'claude-sonnet-5-5' 'ID pinado permanece'

# --- campos de saida ----------------------------------------------------------

$d = Decide (Leitura 59 38)
Assert-Eq $d.falta_min 38 'falta_min'
Assert-Eq $d.sobra_pct 41 'sobra_pct'
Assert-Eq (Decide $null).falta_min '' 'sem leitura: falta_min vazio'

# --- parse da resposta do endpoint --------------------------------------------

$json = '{"five_hour":{"utilization":59.0,"resets_at":"2026-11-16T12:38:00.000000+00:00"},"seven_day":{"utilization":23,"resets_at":"2026-11-20T00:00:00+00:00"},"seven_day_opus":null,"seven_day_sonnet":{"utilization":10.5,"resets_at":null}}'
$l = ConvertTo-LeituraJanelaJson $json
Assert-Eq $l.cinco_pct 59 'parse five_hour.utilization'
Assert-Eq $l.cinco_reset.ToString('yyyy-MM-dd HH:mm') '2026-11-16 12:38' 'parse resets_at em UTC'
Assert-Eq $l.semana_pct 23 'parse seven_day'
Assert-Eq $l.sonnet_pct 10.5 'parse seven_day_sonnet'
Assert-Eq (Decide $l).executor 'claude' 'resposta real -> decisao'

$fuso = ConvertTo-LeituraJanelaJson '{"five_hour":{"utilization":1,"resets_at":"2026-11-16T09:38:00-03:00"}}'
Assert-Eq $fuso.cinco_reset.ToString('HH:mm') '12:38' 'resets_at com offset vira UTC'

Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson 'nao e json')) $true 'JSON malformado -> null'
Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson '')) $true 'vazio -> null'
Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson '{"seven_day":{"utilization":5}}')) $true 'sem five_hour -> null'
Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson '{"five_hour":null}')) $true 'five_hour null -> null'
Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson '{"five_hour":{"utilization":0,"resets_at":null}}')) $true 'resets_at null (janela fechada) -> null'
Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson '{"five_hour":{"utilization":"abc","resets_at":"2026-11-16T12:38:00Z"}}')) $true 'utilization nao numerico -> null'
Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson '{"five_hour":{"utilization":-3,"resets_at":"2026-11-16T12:38:00Z"}}')) $true 'utilization negativo -> null'
Assert-Eq ($null -eq (ConvertTo-LeituraJanelaJson '{"five_hour":{"utilization":50,"resets_at":"amanha"}}')) $true 'resets_at invalido -> null'
Assert-Eq (ConvertTo-LeituraJanelaJson '{"five_hour":{"utilization":140,"resets_at":"2026-11-16T12:38:00Z"}}').cinco_pct 100 'utilization > 100 satura em 100'

Assert-Eq (Get-ModeloClaudePerfil 'plano') 'claude-sonnet-5-5' 'Get-ModeloClaudePerfil plano'
Assert-Eq (Get-ModeloClaudePerfil 'lote') 'claude-sonnet-5-5' 'Get-ModeloClaudePerfil lote (nao haiku; Resolve barra antes)'
Assert-Eq (Get-ModeloClaudePerfil 'varredura') 'claude-haiku-5-5' 'Get-ModeloClaudePerfil varredura'

Write-Host ''
Write-Host "passou=$script:passou falhou=$script:falhou"
if ($script:falhou -gt 0) { exit 1 }
