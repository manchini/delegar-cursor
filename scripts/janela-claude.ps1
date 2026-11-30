# Portao da janela de 5h da Anthropic. Dot-sourced por delegar-cursor.ps1 e
# pelos testes. ConvertTo-/Resolve- sao puras (testaveis sem rede nem cota);
# so Get-LeituraJanela toca disco e rede.
#
# Regra: janela perto de virar E ainda sobra cota -> o brief roda num worker
# 'claude -p' (Sonnet/Haiku) em vez de ir ao Cursor; a cota expiraria sem uso.
# Sem leitura confiavel nunca se inventa folga: fica no Cursor.

$JanelaFaltaMaxMin        = 60   # "perto de virar": faltam no maximo N min
$JanelaSobraMinPct        = 25   # "ainda sobra": pelo menos N% da janela de 5h
$JanelaSemanaMaxPct       = 90   # semana (7d) acima disso: nao gastar Claude
$JanelaSemanaFaltaMaxH    = 24   # "semana perto de virar": faltam no maximo N h
$JanelaSemanaSobraMinPct  = 20   # e ainda sobra pelo menos N% da semana
$JanelaSonnetSemanaMaxPct = 80   # balde semanal do Sonnet acima disso: Haiku
$JanelaCacheSeg           = 120
$JanelaTimeoutSeg         = 5
$JanelaUrl                = 'https://api.anthropic.com/api/oauth/usage'
$JanelaBeta               = 'oauth-2025-04-20'
$JanelaOpusSemanaMaxPct   = 80   # balde semanal do Opus acima disso: critico fica no Cursor
$JanelaPerfisHaiku        = @('varredura')
# lote fica no Cursor (composer); nao gasta Haiku/Sonnet da assinatura.
# critico no Cursor e Opus do pool PAGO; o Opus do Claude Code sai da assinatura.
$JanelaPerfisOpus         = @('critico')
$JanelaModelosClaude      = @('sonnet', 'haiku', 'opus')

function Get-ModeloClaudePerfil([string] $Perfil) {
    if ($JanelaPerfisOpus -contains $Perfil) { return 'opus' }
    if ($JanelaPerfisHaiku -contains $Perfil) { return 'haiku' }
    return 'sonnet'
}

# utilization de um balde -> [double] 0..100, ou $null se ausente/invalido.
function Get-PctBalde($balde) {
    if ($null -eq $balde) { return $null }
    if (-not ($balde.PSObject.Properties.Name -contains 'utilization')) { return $null }
    $v = $balde.utilization
    if ($null -eq $v) { return $null }
    $n = 0.0
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if (-not [double]::TryParse([string]::Format($inv, '{0}', $v), [System.Globalization.NumberStyles]::Float, $inv, [ref] $n)) { return $null }
    if ($n -lt 0) { return $null }
    if ($n -gt 100) { $n = 100.0 }
    return $n
}

# resets_at -> [datetime] UTC, ou $null. ConvertFrom-Json do PS 7 ja entrega
# DateTime; o do 5.1 entrega a string ISO.
function Get-ResetBalde($balde) {
    if ($null -eq $balde) { return $null }
    if (-not ($balde.PSObject.Properties.Name -contains 'resets_at')) { return $null }
    $v = $balde.resets_at
    if ($null -eq $v) { return $null }
    if ($v -is [datetime]) { return $v.ToUniversalTime() }
    if ($v -is [System.DateTimeOffset]) { return $v.UtcDateTime }
    $dto = [System.DateTimeOffset]::MinValue
    $estilo = [System.Globalization.DateTimeStyles]::AssumeUniversal
    if ([System.DateTimeOffset]::TryParse([string] $v, [System.Globalization.CultureInfo]::InvariantCulture, $estilo, [ref] $dto)) {
        return $dto.UtcDateTime
    }
    return $null
}

function Get-PropOpcional($obj, [string] $nome) {
    if ($null -eq $obj) { return $null }
    if ($obj.PSObject.Properties.Name -contains $nome) { return $obj.$nome }
    return $null
}

# Valida a resposta do endpoint na fronteira. Sem five_hour utilizavel -> $null.
function ConvertTo-LeituraJanela($resposta) {
    if ($null -eq $resposta) { return $null }
    $cinco = Get-PropOpcional $resposta 'five_hour'
    $pct = Get-PctBalde $cinco
    $reset = Get-ResetBalde $cinco
    if ($null -eq $pct -or $null -eq $reset) { return $null }
    $semana = Get-PropOpcional $resposta 'seven_day'
    return @{
        cinco_pct  = $pct
        cinco_reset = $reset
        semana_pct = Get-PctBalde $semana
        semana_reset = Get-ResetBalde $semana
        sonnet_pct = Get-PctBalde (Get-PropOpcional $resposta 'seven_day_sonnet')
        opus_pct   = Get-PctBalde (Get-PropOpcional $resposta 'seven_day_opus')
    }
}

function ConvertTo-LeituraJanelaJson([string] $json) {
    if ([string]::IsNullOrWhiteSpace($json)) { return $null }
    try { $obj = $json | ConvertFrom-Json } catch { return $null }
    return ConvertTo-LeituraJanela $obj
}

# Decisao pura. Devolve executor ('cursor'|'claude'), modelo (so no claude),
# motivo, falta_min e sobra_pct (null sem leitura).
function Resolve-ExecutorJanela {
    param(
        $Leitura,
        [Parameter(Mandatory = $true)]
        [datetime] $Agora,
        [string] $Perfil
    )
    $r = @{ executor = 'cursor'; modelo = $null; motivo = ''; falta_min = $null; sobra_pct = $null }
    if ($null -eq $Leitura) { $r.motivo = 'sem leitura'; return $r }
    # Volume mecanico: composer no Cursor. Nao desvia para Claude mesmo com sobra.
    if ($Perfil -eq 'lote') { $r.motivo = 'lote fica no Cursor'; return $r }

    $falta = ($Leitura.cinco_reset - $Agora.ToUniversalTime()).TotalMinutes
    if ($falta -le 0) { $r.motivo = 'resets_at no passado'; return $r }
    $sobra = 100.0 - $Leitura.cinco_pct
    $r.falta_min = [int] [math]::Floor($falta)
    $r.sobra_pct = [int] [math]::Floor($sobra)

    if ($null -ne $Leitura.semana_pct -and $Leitura.semana_pct -ge $JanelaSemanaMaxPct) {
        $r.motivo = "semana em $([int] $Leitura.semana_pct)%"
        return $r
    }
    # A janela de 5h e compartilhada por todos os modelos: sem folga nela nao
    # ha o que gastar, qualquer que seja o estado da semana.
    if ($sobra -lt $JanelaSobraMinPct) { $r.motivo = 'pouca sobra na janela'; return $r }

    $motivo = $null
    if ($falta -le $JanelaFaltaMaxMin) {
        $motivo = 'janela no fim com sobra'
    } elseif ($null -ne $Leitura.semana_pct -and $null -ne $Leitura.semana_reset) {
        # Mesmo raciocinio no balde semanal: sobra que vira em poucas horas expira.
        $faltaSemanaH = ($Leitura.semana_reset - $Agora.ToUniversalTime()).TotalHours
        $sobraSemana = 100.0 - $Leitura.semana_pct
        if ($faltaSemanaH -gt 0 -and $faltaSemanaH -le $JanelaSemanaFaltaMaxH -and $sobraSemana -ge $JanelaSemanaSobraMinPct) {
            $motivo = "semana vira em $([int] [math]::Ceiling($faltaSemanaH))h com $([int] [math]::Floor($sobraSemana))% de sobra"
        }
    }
    if (-not $motivo) { $r.motivo = 'janela longe do fim'; return $r }

    $modelo = Get-ModeloClaudePerfil $Perfil
    if ($modelo -eq 'opus') {
        # Revisao critica nao desce de modelo. Plano Pro: seven_day_opus vem nulo.
        if ($null -eq $Leitura.opus_pct) {
            $r.motivo = 'opus semanal ausente'
            return $r
        }
        if ($Leitura.opus_pct -ge $JanelaOpusSemanaMaxPct) {
            $r.motivo = "opus semanal em $([int] $Leitura.opus_pct)%"
            return $r
        }
        $r.executor = 'claude'
        $r.modelo = 'opus'
        $r.motivo = $motivo
        return $r
    }

    $r.executor = 'claude'
    $r.modelo = $modelo
    $r.motivo = $motivo
    if ($null -ne $Leitura.sonnet_pct -and $Leitura.sonnet_pct -ge $JanelaSonnetSemanaMaxPct) {
        $r.modelo = 'haiku'
        $r.motivo = "$motivo; sonnet semanal em $([int] $Leitura.sonnet_pct)%"
    }
    return $r
}

function Get-CaminhoClaude {
    $cmd = Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Write-AvisoJanela([string] $texto) {
    Write-Host "[delegar] janela: $texto" -ForegroundColor DarkYellow
}

# Le a janela: cache de $JanelaCacheSeg, senao o endpoint OAuth. Qualquer falha
# vira aviso + $null (o portao trata $null como "fica no Cursor"). O token so
# vai para api.anthropic.com; nunca para log, cache ou mensagem.
function Get-LeituraJanela {
    param([switch] $SemCache)
    $cache = Join-Path $env:TEMP 'delegar-cursor-janela.json'
    $agora = (Get-Date).ToUniversalTime()

    if (-not $SemCache -and (Test-Path $cache)) {
        $idade = ((Get-Date) - (Get-Item $cache).LastWriteTime).TotalSeconds
        if ($idade -lt $JanelaCacheSeg) {
            $doCache = ConvertTo-LeituraJanelaJson (Get-Content -Path $cache -Raw -Encoding UTF8)
            # Cache com reset vencido mente justo quando a janela acabou de reabrir.
            if ($doCache -and $doCache.cinco_reset -gt $agora) { return $doCache }
        }
    }

    $cred = Join-Path $env:USERPROFILE '.claude\.credentials.json'
    if (-not (Test-Path $cred)) { Write-AvisoJanela 'sem ~/.claude/.credentials.json (claude logado por OAuth?)'; return $null }
    $token = $null
    try {
        $oauth = (Get-Content -Path $cred -Raw -Encoding UTF8 | ConvertFrom-Json).claudeAiOauth
        $token = [string] $oauth.accessToken
        $expira = [double] $oauth.expiresAt
    } catch {
        Write-AvisoJanela 'credenciais ilegiveis'
        return $null
    }
    if (-not $token) { Write-AvisoJanela 'credenciais sem accessToken OAuth'; return $null }
    $agoraMs = [double] ([System.DateTimeOffset] $agora).ToUnixTimeMilliseconds()
    if ($expira -gt 0 -and $expira -le $agoraMs) {
        # Sem refresh aqui: quem renova o token e o proprio Claude Code.
        Write-AvisoJanela 'token OAuth expirado'
        return $null
    }

    $versao = '0.0.0'
    $exe = Get-CaminhoClaude
    if ($exe) {
        $pref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $v = [string] (& $exe --version 2>$null | Select-Object -First 1)
            if ($v -match '(\d+\.\d+\.\d+)') { $versao = $Matches[1] }
        } catch {
            Write-AvisoJanela 'claude --version falhou; seguindo com versao generica'
        } finally {
            $ErrorActionPreference = $pref
        }
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $headers = @{ Authorization = "Bearer $token"; 'anthropic-beta' = $JanelaBeta }
        # Sem User-Agent claude-code/<versao> o endpoint devolve 429.
        $resp = Invoke-RestMethod -Uri $JanelaUrl -Method Get -Headers $headers -UserAgent "claude-code/$versao" -TimeoutSec $JanelaTimeoutSeg
    } catch {
        $codigo = ''
        if ($_.Exception.PSObject.Properties.Name -contains 'Response' -and $_.Exception.Response) {
            $codigo = " HTTP $([int] $_.Exception.Response.StatusCode)"
        }
        Write-AvisoJanela "endpoint de uso falhou$codigo ($($_.Exception.GetType().Name))"
        return $null
    }

    $leitura = ConvertTo-LeituraJanela $resp
    if (-not $leitura) { Write-AvisoJanela 'resposta sem five_hour utilizavel (janela fechada ou formato mudou)'; return $null }
    try {
        $semBomJ = New-Object System.Text.UTF8Encoding($false)
        # So os baldes que a regra usa: a resposta inteira traz gasto e dados da conta.
        $paraCache = $resp | Select-Object five_hour, seven_day, seven_day_sonnet, seven_day_opus
        [System.IO.File]::WriteAllText($cache, ($paraCache | ConvertTo-Json -Depth 4), $semBomJ)
    } catch {
        Write-AvisoJanela "nao gravou o cache ($($_.Exception.GetType().Name))"
    }
    return $leitura
}

function Format-PctJanela($v) {
    if ($null -eq $v) { return 'n/d' }
    return "$([int] $v)%"
}

# Modo -Janela: imprime a leitura e a decisao para o perfil. 0 com leitura, 1 sem.
function Show-Janela([string] $Perfil) {
    $leitura = Get-LeituraJanela
    $dec = Resolve-ExecutorJanela -Leitura $leitura -Agora (Get-Date) -Perfil $Perfil
    if (-not $leitura) {
        Write-Host '[janela] sem leitura -> cursor' -ForegroundColor Yellow
        return 1
    }
    $resetLocal = $leitura.cinco_reset.ToLocalTime().ToString('HH:mm')
    Write-Host "[janela] 5h: usado=$(Format-PctJanela $leitura.cinco_pct) sobra=$($dec.sobra_pct)% falta=$($dec.falta_min)min (reset $resetLocal)" -ForegroundColor Cyan
    $resetSemana = if ($leitura.semana_reset) { " (reset $($leitura.semana_reset.ToLocalTime().ToString('dd/MM HH:mm')))" } else { '' }
    Write-Host "[janela] 7d: $(Format-PctJanela $leitura.semana_pct)$resetSemana | sonnet 7d: $(Format-PctJanela $leitura.sonnet_pct) | opus 7d: $(Format-PctJanela $leitura.opus_pct)" -ForegroundColor DarkGray
    $alvo = if ($dec.executor -eq 'claude') { "claude/$($dec.modelo)" } else { 'cursor' }
    Write-Host "[janela] perfil=$Perfil -> $alvo ($($dec.motivo))" -ForegroundColor Cyan
    return 0
}
