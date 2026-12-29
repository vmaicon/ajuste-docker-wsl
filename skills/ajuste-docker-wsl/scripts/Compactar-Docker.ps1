<#
.SYNOPSIS
    Utilitario interativo para limpeza do Docker e compactacao de arquivos VHDX (WSL 2) via DiskPart.
.DESCRIPTION
    Permite limpar cache/imagens/volumes do Docker, executar fstrim, encerrar o WSL e
    compactar os discos virtuais (.vhdx) usando diskpart, registrando tudo em arquivo de log.
.PARAMETER Completo
    Vai direto ao fluxo unico, sem passar pelo menu: diagnostico no WSL, uma confirmacao, limpeza do cache de build, compactacao e retorno do Docker.
.PARAMETER Simular
    Mostra o que o fluxo completo faria, sem alterar nada.
.PARAMETER AbrirDocker
    Com -Simular: abre o Docker Desktop, se estiver desligado, sem perguntar.
.PARAMETER MinimoGB
    Ganho minimo para compactar um disco no fluxo completo.
.PARAMETER Avancado
    Abre direto o menu de ferramentas avancadas.
.NOTES
    Sem parametros, abre o menu. A permissao de administrador so e pedida quando a opcao precisa dela.
#>
param(
    [switch]$Completo,
    [switch]$Simular,
    [switch]$Avancado,
    [switch]$AbrirDocker,
    [double]$MinimoGB = 5,
    [string]$OrigemSid # uso interno: conta que pediu a elevacao
)

# ========================
# Configuracao de Log
# ========================
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$LogDir = Join-Path $ScriptDir "logs"
if (-not (Test-Path $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
}
$Timestamp = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
$LogFile = Join-Path $LogDir "compactar-docker_$Timestamp.log"

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet("INFO", "OK", "WARN", "ERROR")]
        [string]$Level = "INFO"
    )
    $time = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$time] [$Level] $Message"
    Add-Content -Path $LogFile -Value $line -Encoding UTF8

    switch ($Level) {
        "INFO"  { Write-Host $line -ForegroundColor Cyan }
        "OK"    { Write-Host $line -ForegroundColor Green }
        "WARN"  { Write-Host $line -ForegroundColor Yellow }
        "ERROR" { Write-Host $line -ForegroundColor Red }
    }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Confirm-Sim {
    # Aceita SIM em maiusculas ou minusculas. Outra resposta pergunta de novo, para um engano nao cancelar tudo.
    param([string]$Pergunta)
    Write-Log "Aguardando confirmacao do usuario." "INFO"
    for ($i = 1; $i -le 3; $i++) {
        $r = "$(Read-Host "`n$Pergunta Digite SIM para continuar ou N para cancelar")".Trim()
        if ($r -eq 'SIM') { Write-Log "Confirmado pelo usuario." "INFO"; return $true }
        if ($r -in 'N', 'NAO', "N$([char]0xC3)O") { Write-Log "Cancelado: o usuario respondeu nao. Nada foi alterado." "WARN"; return $false }
        $motivo = if ($r) { 'resposta diferente de SIM' } else { 'resposta vazia' }
        Write-Log "Nao confirmado ($motivo), tentativa $i de 3." "WARN"
    }
    Write-Log "Cancelado: 3 respostas sem confirmacao. Nada foi alterado." "WARN"
    return $false
}

function Read-SimNao {
    # Pergunta de item opcional. Sem resposta clara, vale nao.
    param([string]$Pergunta)
    for ($i = 1; $i -le 3; $i++) {
        $r = "$(Read-Host "`n$Pergunta [S/N]")".Trim()
        if ($r -in 'S', 'SIM') { Write-Log "$Pergunta Resposta: sim." "INFO"; return $true }
        if ($r -in 'N', 'NAO', "N$([char]0xC3)O") { break }
    }
    Write-Log "$Pergunta Resposta: nao." "INFO"
    return $false
}

function Start-Elevado {
    # Abre outra janela deste script como administrador. Devolve $false se nao abrir.
    param([string]$Modo)
    if ($PSCommandPath -like '\\*') {
        Write-Log "Rode a copia do C: (use o atalho criado pelo Instalar.cmd): a pasta do WSL some no desligamento." "ERROR"
        return $false
    }
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" $Modo -MinimoGB $($MinimoGB.ToString([Globalization.CultureInfo]::InvariantCulture)) -OrigemSid $(Get-SidAtual)"
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList $a -ErrorAction Stop }
    catch { Write-Log "Permissao de administrador recusada. Nada foi alterado." "WARN"; return $false }
    Write-Log "Continua na janela de administrador, que tem log proprio." "INFO"
    return $true
}

function Get-DockerVhdxFiles {
    # Pasta registrada no WSL (pode estar em outra unidade); senao, o caminho padrao.
    $basePath = Join-Path $env:LOCALAPPDATA "Docker\wsl"
    $registered = Get-ChildItem "HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss" -ErrorAction SilentlyContinue |
        Get-ItemProperty | Where-Object { $_.DistributionName -eq "docker-desktop" } |
        Select-Object -First 1 -ExpandProperty BasePath
    if ($registered) {
        $candidate = Split-Path ($registered -replace '^\\\\\?\\', '')
        if (Test-Path (Join-Path $candidate "disk\docker_data.vhdx")) { $basePath = $candidate }
    }
    if (-not (Test-Path $basePath)) {
        Write-Log "Diretorio do Docker nao encontrado: $basePath" "WARN"
        return @()
    }
    return Get-ChildItem -Path $basePath -Recurse -Filter "*.vhdx" -ErrorAction SilentlyContinue |
        Select-Object FullName, @{N='SizeGB';E={[math]::Round($_.Length / 1GB, 2)}}
}

function Show-CurrentStatus {
    Write-Log "Consultando status atual do Docker, WSL e arquivos VHDX..." "INFO"

    Write-Host "`n--- Arquivos VHDX encontrados ---" -ForegroundColor White
    $vhdxFiles = Get-DockerVhdxFiles
    if ($vhdxFiles.Count -gt 0) {
        foreach ($f in $vhdxFiles) {
            Write-Host ("  {0}  |  {1} GB" -f $f.FullName, $f.SizeGB)
            Write-Log ("VHDX: {0} ({1} GB)" -f $f.FullName, $f.SizeGB) "INFO"
        }
    } else {
        Write-Host "  Nenhum arquivo .vhdx encontrado no caminho padrao." -ForegroundColor Yellow
    }

    Write-Host "`n--- Distribuicoes WSL em execucao ---" -ForegroundColor White
    $wslRunning = wsl --list --running 2>&1
    $wslRunning | ForEach-Object { Write-Host "  $_" }
    Write-Log ("WSL em execucao: " + ($wslRunning -join " | ")) "INFO"

    Write-Host "`n--- Uso de disco do Docker (docker system df) ---" -ForegroundColor White
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        $dfOutput = docker system df 2>&1
        if ($LASTEXITCODE -eq 0) {
            $dfOutput | ForEach-Object { Write-Host "  $_" }
            Write-Log ("docker system df:`n" + ($dfOutput -join "`n")) "INFO"
        } else {
            Write-Host "  Docker Desktop nao esta em execucao no momento." -ForegroundColor Yellow
            Write-Log "Docker Desktop offline ao executar docker system df." "WARN"
        }
    } else {
        Write-Log "Comando 'docker' nao encontrado no PATH." "WARN"
    }
}

function Invoke-BuildCachePrune {
    Write-Log "Iniciando limpeza do cache de build (docker builder prune -a -f)..." "INFO"
    $output = docker builder prune -a -f 2>&1
    if ($LASTEXITCODE -eq 0) {
        $output | ForEach-Object { Write-Host $_ }
        Write-Log ("Cache de build limpo com sucesso.`n" + ($output -join "`n")) "OK"
        return $true
    } else {
        Write-Log ("Falha ao limpar cache de build: " + ($output -join " ")) "ERROR"
        return $false
    }
}

function Invoke-SystemPrune {
    param([switch]$IncludeVolumes)

    if ($IncludeVolumes) {
        Write-Host "`nATENCAO: Esta opcao remove DEFINITIVAMENTE volumes nao utilizados (incluindo bancos de dados)." -ForegroundColor Red
        $confirm = Read-Host "Digite SIM para confirmar"
        if ($confirm -ne "SIM") {
            Write-Log "Limpeza completa com volumes cancelada pelo usuario." "WARN"
            return
        }
        $cmdArgs = @("system", "prune", "-a", "--volumes", "-f")
        Write-Log "Executando docker system prune -a --volumes -f..." "INFO"
    } else {
        $cmdArgs = @("system", "prune", "-a", "-f")
        Write-Log "Executando docker system prune -a -f (preservando volumes)..." "INFO"
    }

    $output = docker @cmdArgs 2>&1
    if ($LASTEXITCODE -eq 0) {
        $output | ForEach-Object { Write-Host $_ }
        Write-Log ("Limpeza do sistema concluida.`n" + ($output -join "`n")) "OK"
    } else {
        Write-Log ("Falha na limpeza do sistema: " + ($output -join " ")) "ERROR"
    }
}

function Invoke-DockerFstrim {
    Write-Log "Executando fstrim em /var/lib/docker via conteiner alpine..." "INFO"
    $output = docker run --rm --privileged --pid=host alpine:3 nsenter -t 1 -m -- fstrim -v /var/lib/docker 2>&1
    if ($LASTEXITCODE -eq 0) {
        $output | ForEach-Object { Write-Host $_ }
        Write-Log ("fstrim concluido: " + ($output -join " | ")) "OK"
        return $true
    } else {
        Write-Log ("Falha ao executar fstrim (verifique se o Docker Desktop esta aberto): " + ($output -join " ")) "ERROR"
        return $false
    }
}

function Stop-DockerAndWsl {
    Write-Log "Verificando processos do Docker Desktop..." "INFO"
    $dockerProcs = Get-Process -Name "Docker Desktop" -ErrorAction SilentlyContinue
    if ($dockerProcs) {
        Write-Host "`nFeche o Docker Desktop pela bandeja do sistema (Quit Docker Desktop)." -ForegroundColor Yellow
        $choice = Read-Host "Pressione ENTER apos fechar, ou digite F para encerrar o processo automaticamente"
        if ($choice -eq "F" -or $choice -eq "f") {
            Write-Log "Encerrando processo 'Docker Desktop'..." "WARN"
            Stop-Process -Name "Docker Desktop" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
        }
    }

    Write-Log "Executando wsl --shutdown..." "INFO"
    wsl --shutdown
    Start-Sleep -Seconds 3

    $running = (wsl --list --running 2>&1) -join " "
    Write-Log "Status apos wsl --shutdown: $running" "INFO"
}

function Invoke-DiskPartCompact {
    param([string]$Path)
    if (-not (Test-IsAdmin)) {
        Write-Log "Privilegios de Administrador sao necessarios para executar o diskpart." "ERROR"
        Write-Host "Reabra o PowerShell como Administrador e tente novamente." -ForegroundColor Red
        return
    }

    $vhdxFiles = if ($Path) { @() } else { @(Get-DockerVhdxFiles) }
    if ($Path) {
        $selectedFile = $Path
    } elseif ($vhdxFiles.Count -eq 0) {
        $manualPath = Read-Host "Nenhum VHDX encontrado no caminho padrao. Informe o caminho completo do .vhdx"
        if (-not (Test-Path $manualPath)) {
            Write-Log "Caminho invalido: $manualPath" "ERROR"
            return
        }
        $selectedFile = $manualPath
    } elseif ($vhdxFiles.Count -eq 1) {
        $selectedFile = $vhdxFiles[0].FullName
    } else {
        Write-Host "`nSelecione o arquivo .vhdx para compactar:" -ForegroundColor White
        for ($i = 0; $i -lt $vhdxFiles.Count; $i++) {
            Write-Host ("  [{0}] {1} ({2} GB)" -f ($i + 1), $vhdxFiles[$i].FullName, $vhdxFiles[$i].SizeGB)
        }
        $idxInput = Read-Host "Numero do arquivo"
        $idx = 0
        if (-not [int]::TryParse($idxInput, [ref]$idx) -or $idx -lt 1 -or $idx -gt $vhdxFiles.Count) {
            Write-Log "Selecao invalida de arquivo VHDX." "WARN"
            return
        }
        $selectedFile = $vhdxFiles[$idx - 1].FullName
    }

    $sizeBeforeBytes = (Get-Item $selectedFile).Length
    $sizeBeforeGB = [math]::Round($sizeBeforeBytes / 1GB, 2)
    Write-Log "Iniciando compactacao de: $selectedFile (Tamanho inicial: $sizeBeforeGB GB)" "INFO"

    $dpScriptPath = Join-Path $env:TEMP "compact_docker_$Timestamp.txt"
    $dpCommands = @(
        "select vdisk file=""$selectedFile"""
        "attach vdisk readonly"
        "compact vdisk"
        "detach vdisk"
        "exit"
    )
    # O diskpart so entende acentos no caminho com a codificacao OEM.
    Set-Content -Path $dpScriptPath -Value $dpCommands -Encoding Oem

    try {
        diskpart /s $dpScriptPath 2>&1 | Tee-Object -Variable dpOutput | ForEach-Object { Write-Host $_ }
        $dpExit = $LASTEXITCODE
        Write-Log ("Saida do diskpart (codigo $dpExit):`n" + ($dpOutput -join "`n")) $(if ($dpExit -eq 0) { "OK" } else { "ERROR" })

        $sizeAfterBytes = (Get-Item $selectedFile).Length
        $sizeAfterGB = [math]::Round($sizeAfterBytes / 1GB, 2)
        $savedGB = [math]::Round(($sizeBeforeBytes - $sizeAfterBytes) / 1GB, 2)

        Write-Host "`n--- Resultado da compactacao ---" -ForegroundColor Green
        Write-Host "  Antes : $sizeBeforeGB GB"
        Write-Host "  Depois: $sizeAfterGB GB"
        Write-Host "  Economizado: $savedGB GB"
        Write-Log "Resultado: Antes=$sizeBeforeGB GB | Depois=$sizeAfterGB GB | Economizado=$savedGB GB" "OK"
        return $dpExit -eq 0
    } finally {
        if (Test-Path $dpScriptPath) {
            Remove-Item $dpScriptPath -Force -ErrorAction SilentlyContinue
        }
    }
}

# ========================
# Fluxo completo (-Completo / -Simular)
# ========================
function Test-NaTomada {
    Add-Type -AssemblyName System.Windows.Forms
    return [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -ne 'Offline'
}

function Test-DockerAtivo {
    docker info --format '{{.ServerVersion}}' 2>&1 | Out-Null
    return $LASTEXITCODE -eq 0
}

function Start-DockerDesktop {
    if (Test-DockerAtivo) { return $true }
    Write-Log "Abrindo o Docker Desktop; costuma levar de 1 a 2 minutos..." "INFO"
    docker desktop start --timeout 240 2>&1 | Out-Null
    for ($i = 0; $i -lt 24; $i++) {
        if (Test-DockerAtivo) { return $true }
        Start-Sleep -Seconds 5
    }
    return $false
}

function Get-DistrosWsl {
    # Distribuicoes registradas para este usuario, sem as internas do Docker; a padrao vem primeiro.
    $chave = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    $padrao = (Get-ItemProperty $chave -ErrorAction SilentlyContinue).DefaultDistribution
    Get-ChildItem $chave -ErrorAction SilentlyContinue | Get-ItemProperty |
        Where-Object { $_.DistributionName -and $_.BasePath -and $_.DistributionName -notlike 'docker-desktop*' } |
        Sort-Object { $_.PSChildName -ne $padrao } | ForEach-Object {
            $arq = if ($_.VhdFileName) { $_.VhdFileName } else { 'ext4.vhdx' }
            [pscustomobject]@{
                Nome    = $_.DistributionName
                Wsl2    = [bool]($_.Flags -band 8) # "Version" nao distingue WSL 1 de WSL 2
                Caminho = Join-Path ($_.BasePath -replace '^\\\\\?\\', '') $arq
            }
        }
}

function ConvertFrom-Df {
    # Bytes usados, a partir da saida de "df -Pk"; 0 se nao reconhecer.
    param($Saida)
    foreach ($l in $Saida) { if ("$l" -match '^\S+\s+\d+\s+(\d+)\s+\d+\s+\d+%') { return [long]$matches[1] * 1KB } }
    return [long]0
}

function Get-UsoDistro {
    param([string]$Nome)
    ConvertFrom-Df (wsl.exe -d $Nome -u root -e df -Pk / 2>&1)
}

function Get-ImagemMedicao {
    $imagens = 'alpine:3', 'alpine:latest', 'busybox:latest', 'caddy:2-alpine', 'nginx:alpine', 'postgres:latest', 'mariadb:11', 'debian:latest', 'ubuntu:latest'
    foreach ($i in $imagens) {
        docker image inspect $i 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { return $i }
    }
}

function Get-UsoDocker {
    param([switch]$SemBaixar)
    $img = Get-ImagemMedicao
    if (-not $img) {
        if ($SemBaixar) { return [long]0 }
        Write-Log "Baixando a imagem alpine:3 para medir o disco do Docker..." "INFO"
        docker pull alpine:3 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { return [long]0 }
        $img = 'alpine:3'
    }
    ConvertFrom-Df (docker run --rm --pull never --network none --entrypoint df $img -Pk / 2>&1)
}

function Test-DiscoCompactavel {
    param([string]$Nome, [string]$Caminho)
    $f = Get-Item -LiteralPath $Caminho -Force -ErrorAction SilentlyContinue
    if (-not $f) { Write-Log "${Nome}: disco nao encontrado em $Caminho; ignorado." "WARN"; return $false }
    if ($f.Attributes -band [IO.FileAttributes]::SparseFile) {
        Write-Log "${Nome}: disco esparso, que o diskpart nao compacta; ignorado." "WARN"; return $false
    }
    return $true
}

function Get-Discos {
    param([bool]$Docker, [switch]$SemBaixar)
    $novo = {
        param($tipo, $nome, $caminho, $usado)
        $tam = (Get-Item -LiteralPath $caminho -Force).Length
        [pscustomobject]@{ Tipo = $tipo; Nome = $nome; Caminho = $caminho; Tamanho = $tam; Usado = $usado; Ganho = $tam - $usado }
    }
    if ($Docker) {
        $todos = @(Get-DockerVhdxFiles | ForEach-Object FullName)
        $c = @($todos -like '*\docker_data.vhdx') + @($todos -like '*\data\ext4.vhdx') | Select-Object -First 1
        if (-not $c) { Write-Log "Docker: disco de dados nao encontrado; ignorado." "WARN" }
        elseif (Test-DiscoCompactavel 'Docker' $c) {
            $u = Get-UsoDocker -SemBaixar:$SemBaixar
            if ($u -gt 0) { & $novo 'docker' 'Docker' $c $u }
            else { Write-Log "Docker: uso interno nao medido (nenhuma imagem local serve para medir); ignorado." "WARN" }
        }
    }
    foreach ($d in @(Get-DistrosWsl)) {
        if (-not $d.Wsl2) { Write-Log "$($d.Nome): usa WSL 1, sem disco virtual; ignorada." "WARN"; continue }
        if (-not (Test-DiscoCompactavel $d.Nome $d.Caminho)) { continue }
        $u = Get-UsoDistro $d.Nome
        if ($u -gt 0) { & $novo 'wsl' $d.Nome $d.Caminho $u }
        else { Write-Log "$($d.Nome): uso interno nao medido; ignorada." "WARN" }
    }
}

function Show-Diagnostico {
    # Relatorio detalhado, somente leitura. O fluxo nao depende dele.
    $sh = Join-Path $ScriptDir 'diagnostico.sh'
    $d = @(Get-DistrosWsl) | Where-Object { $_.Wsl2 } | Select-Object -First 1
    if (-not (Test-Path -LiteralPath $sh)) { Write-Log "Diagnostico detalhado pulado: diagnostico.sh nao esta junto deste script." "WARN"; return }
    if (-not $d) { Write-Log "Diagnostico detalhado pulado: nenhuma distribuicao WSL 2 alem do Docker." "WARN"; return }
    Write-Log "Diagnostico detalhado pelo $($d.Nome)..." "INFO"
    $p = "$(wsl.exe -d $d.Nome -e wslpath -u ($sh -replace '\\', '/') 2>&1)".Trim()
    $linhas = @(wsl.exe -d $d.Nome -e bash $p 2>&1 | ForEach-Object { "$_" })
    $linhas | ForEach-Object { Write-Host $_ }
    Add-Content -Path $LogFile -Value ($linhas -join "`r`n") -Encoding UTF8
    if ($linhas -notcontains '== Resultado ==') { Write-Log "O diagnostico detalhado nao terminou; o fluxo segue sem ele." "WARN" }
}

function Test-Requisitos {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Write-Log "Docker nao encontrado. Instale o Docker Desktop. Nada foi alterado." "ERROR"; return $false
    }
    docker desktop version 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Log "Este Docker nao tem o comando 'docker desktop'. Atualize o Docker Desktop. Nada foi alterado." "ERROR"; return $false
    }
    if ($OrigemSid -and $OrigemSid -ne (Get-SidAtual)) {
        Write-Log "O administrador informado e outra conta do Windows, que nao enxerga os seus discos do WSL. Nada foi alterado." "ERROR"; return $false
    }
    return $true
}

function Get-SidAtual { [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }

function Get-CacheRecuperavel {
    # "Private" e o que sai de fato; "Shared" continua preso as imagens. (docker system df mede volumes e e lento.)
    $du = @(docker buildx du 2>&1 | ForEach-Object { "$_" })
    $l = $du | Where-Object { $_ -match '^Private:' } | Select-Object -First 1
    if (-not $l) { $l = $du | Where-Object { $_ -match '^Reclaimable:' } | Select-Object -First 1 }
    if ("$l" -cmatch ':\s*([\d.]+)\s*(TB|GB|MB|kB|B)') {
        $fator = @{ TB = 1e12; GB = 1e9; MB = 1e6; kB = 1e3; B = 1 }[$matches[2]]
        return [long]([double]$matches[1] * $fator)
    }
    return [long]0
}

function Get-VersoesVsCode {
    # Versoes antigas do VS Code Server no volume dos dev containers; as 2 mais recentes ficam de fora.
    param([string]$Volume = 'vscode')
    docker volume inspect $Volume 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { return }
    $img = Get-ImagemMedicao
    if (-not $img) { Write-Log "Versoes do VS Code Server nao medidas: nenhuma imagem local serve para medir." "WARN"; return }
    # Sem aspas duplas: o PowerShell 5.1 as perde ao chamar o docker.
    $sh = 'cd /v/vscode-server/bin 2>/dev/null || exit 0; for a in *; do for d in $(ls -t $a | tail -n +3); do du -sk $a/$d; done; done'
    docker run --rm --pull never --network none -v "${Volume}:/v:ro" --entrypoint sh $img -c $sh 2>&1 | ForEach-Object {
        if ("$_" -match '^(\d+)\s+([\w-]+/[0-9a-f]{40})$') { [pscustomobject]@{ Pasta = $matches[2]; Tamanho = [long]$matches[1] * 1KB } }
    }
}

function Test-VsCodeEmUso {
    param([string]$Volume = 'vscode')
    $c = docker ps -q --filter "volume=$Volume" 2>&1
    return ($LASTEXITCODE -ne 0) -or [bool]$c
}

function Remove-VersoesVsCode {
    # Apaga so as pastas recebidas.
    param([string[]]$Pastas, [string]$Volume = 'vscode')
    if (Test-VsCodeEmUso $Volume) { Write-Log "VS Code Server: ha um dev container ligado; nenhuma versao foi apagada." "WARN"; return }
    $o = docker run --rm --pull never --network none -v "${Volume}:/v" --entrypoint sh (Get-ImagemMedicao) -c 'cd /v/vscode-server/bin && rm -rf -- $@' x $Pastas 2>&1
    if ($LASTEXITCODE -eq 0) { Write-Log "VS Code Server: $($Pastas.Count) versoes antigas apagadas." "OK" }
    else { Write-Log "Falha ao apagar versoes do VS Code Server: $o" "ERROR" }
}

function Get-ApiDocker {
    # Consulta a API do Docker pelo canal do Windows. "docker system df" daria o mesmo, mas mede volumes e e lento.
    param([string]$Rota)
    $canal = "$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>&1)" -replace '^npipe:/+\./pipe/', ''
    $p = New-Object IO.Pipes.NamedPipeClientStream '.', $canal, 'InOut', 'Asynchronous'
    try {
        $p.Connect(5000)
        $b = [Text.Encoding]::ASCII.GetBytes("GET $Rota HTTP/1.0`r`nHost: docker`r`n`r`n")
        $p.Write($b, 0, $b.Length)
        $m = New-Object IO.MemoryStream
        if (-not $p.CopyToAsync($m).Wait(90000)) { throw 'sem resposta em 90 segundos' }
        $cab, $corpo = [Text.Encoding]::UTF8.GetString($m.ToArray()) -split "`r`n`r`n", 2
        if ($cab -notmatch '^HTTP/1\.\d 200') { throw ($cab -split "`r`n")[0] }
        return $corpo | ConvertFrom-Json
    } finally { $p.Dispose() }
}

function Get-ImagensSemContainer {
    # Imagens que nenhum container usa, ligado ou parado. Devolve $null se nao der para ter certeza.
    try {
        $df = Get-ApiDocker '/system/df?type=image'
        $ids = @(docker ps -aq 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "$ids" }
        $nomes = @()
        if ($ids) {
            $nomes = @(docker inspect --format '{{.Config.Image}}' $ids 2>&1)
            if ($LASTEXITCODE -ne 0) { throw "$nomes" }
        }
    } catch { Write-Log "Imagens sem container nao verificadas: $_" "WARN"; return $null }
    # Protege tambem pelo nome (o container pode ter nascido de uma versao anterior da imagem) e as que este script usa.
    $nomes = @($nomes | ForEach-Object { if ($_ -match ':[^/]+$') { $_ } else { "${_}:latest" } }) + 'alpine:3' + @(Get-ImagemMedicao)
    $todas = if ($df.ImageUsage.Items) { $df.ImageUsage.Items } else { $df.Images }
    $lista = @(); $fica = [long]0
    foreach ($i in $todas) {
        if ($i.Containers -ne 0) { continue }
        $tags = @($i.RepoTags | Where-Object { $_ -and $_ -ne '<none>:<none>' })
        $so = $i.Size - [math]::Max([long]0, [long]$i.SharedSize)
        if ($tags | Where-Object { $nomes -contains $_ }) { $fica += $so; continue }
        $lista += [pscustomobject]@{ Refs = $(if ($tags) { $tags } else { @($i.Id) }); Tamanho = [long]$i.Size; So = [long]$so }
    }
    # O total do Docker conta uma vez as camadas compartilhadas; sem ele, soma so o que e exclusivo de cada imagem.
    $ganho = if ($df.ImageUsage.Reclaimable) { [math]::Max([long]0, [long]$df.ImageUsage.Reclaimable - $fica) } else { [long]($lista | Measure-Object So -Sum).Sum }
    [pscustomobject]@{ Lista = @($lista | Sort-Object Tamanho -Descending); Ganho = [long]$ganho }
}

function Remove-Imagens {
    # Sem --force: o Docker recusa se um container tiver passado a usar a imagem.
    param($Lista)
    $ok = 0
    foreach ($i in $Lista) {
        $o = docker image rm $i.Refs 2>&1
        if ($LASTEXITCODE -eq 0) { $ok++ } else { Write-Log "Imagem mantida ($($i.Refs -join ', ')): $o" "WARN" }
    }
    Write-Log "Imagens sem container apagadas: $ok de $(@($Lista).Count)." "OK"
}

function Get-ContainersAtivos {
    # Devolve $null se a consulta falhar.
    $c = @(docker ps --format '{{.Names}}' 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { return $null }
    return ,$c
}

function Invoke-WslFstrim {
    param([string]$Nome)
    Write-Log "Executando fstrim em $Nome..." "INFO"
    $o = wsl.exe -d $Nome -u root -e fstrim -v / 2>&1
    if ($LASTEXITCODE -eq 0) { Write-Log "fstrim em ${Nome}: $o" "OK"; return $true }
    Write-Log "Falha no fstrim em ${Nome}: $o" "ERROR"
    return $false
}

function Stop-Tudo {
    Write-Log "Fechando o Docker Desktop..." "INFO"
    if (Test-DockerAtivo) {
        docker desktop stop --timeout 180 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Log "O Docker Desktop nao fechou no tempo esperado." "ERROR"; return $false }
    }
    Write-Log "Executando wsl --shutdown..." "INFO"
    wsl.exe --shutdown 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Log "Falha no wsl --shutdown." "ERROR"; return $false }
    return $true
}

function Test-VhdxLivre {
    param([string]$Path)
    for ($i = 0; $i -lt 15; $i++) {
        try {
            $f = [IO.File]::Open($Path, 'Open', 'ReadWrite', 'None')
            $f.Close()
            return $true
        } catch { Start-Sleep -Seconds 2 }
    }
    return $false
}

function Dismount-Vhdx {
    # Garante que o disco nao fique anexado se a compactacao parar no meio.
    param([string]$Path)
    $img = Get-DiskImage -ImagePath $Path -ErrorAction SilentlyContinue
    if ($img -and $img.Attached) {
        Dismount-DiskImage -ImagePath $Path -ErrorAction SilentlyContinue | Out-Null
        Write-Log "Disco desanexado: $Path" "WARN"
    }
}

function Set-Suspensao {
    param([bool]$Permitir)
    if (-not ('Energia.Api' -as [type])) {
        Add-Type -Namespace Energia -Name Api -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
    }
    $f = if ($Permitir) { 2147483648 } else { 2147483649 }
    [Energia.Api]::SetThreadExecutionState([uint32]$f) | Out-Null
}

function Restore-Containers {
    param([string[]]$Antes)
    if (-not (Start-DockerDesktop)) {
        Write-Log "O Docker nao respondeu. Abra o Docker Desktop manualmente. Containers que estavam ativos: $($Antes -join ', ')" "ERROR"
        return
    }
    if (-not $Antes) { return }
    Start-Sleep -Seconds 10 # tempo para as politicas de reinicio
    $agora = Get-ContainersAtivos
    foreach ($c in $Antes) {
        if ($agora -notcontains $c) { docker start $c 2>&1 | Out-Null }
    }
    $agora = Get-ContainersAtivos
    $faltam = @($Antes | Where-Object { $agora -notcontains $_ })
    if ($faltam) { Write-Log "Containers que nao voltaram: $($faltam -join ', ')" "WARN" }
    else { Write-Log "Os $($Antes.Count) containers que estavam ativos voltaram." "OK" }
}

function Invoke-FluxoCompleto {
    param([switch]$Simular, [switch]$Perguntar, [switch]$AbrirDocker, [double]$MinimoGB = 5)
    $gb = { param($b) '{0:N1} GB' -f ($b / 1GB) }

    if (-not $Simular -and -not (Test-NaTomada)) {
        Write-Log "Ligue o notebook na tomada e rode de novo. Nada foi alterado." "ERROR"; return
    }
    if (-not (Test-Requisitos)) { return }
    $docker = Test-DockerAtivo
    if (-not $docker) {
        # A analise so abre o Docker com permissao: containers com reinicio automatico voltam a rodar.
        $abrir = -not $Simular -or $AbrirDocker
        if (-not $abrir -and $Perguntar) { $abrir = Read-SimNao "O Docker esta desligado. Abrir agora para medir o disco dele?" }
        if ($abrir) { $docker = Start-DockerDesktop }
        elseif (-not $Perguntar) { Write-Log "O Docker esta desligado. Use -AbrirDocker para abri-lo antes da analise." "WARN" }
    }
    if (-not $docker) { Write-Log "Docker indisponivel: o disco dele fica de fora." "WARN" }

    Show-Diagnostico
    Write-Log "Medindo os discos..." "INFO"
    $discos = @(Get-Discos -Docker $docker -SemBaixar:$Simular)
    if (-not $discos) { Write-Log "Nenhum disco pode ser medido. Nada foi alterado." "ERROR"; return }
    $cache = if ($docker) { Get-CacheRecuperavel } else { [long]0 }
    foreach ($d in $discos) { if ($d.Tipo -eq 'docker') { $d.Ganho += $cache } }

    Write-Host "`n--- Ganho estimado ---" -ForegroundColor White
    foreach ($d in $discos) {
        $extra = if ($d.Tipo -eq 'docker' -and $cache) { " (inclui $(& $gb $cache) de cache de build)" } else { "" }
        Write-Log ("{0}: {1}, ganho de ate {2}{3} em {4}" -f $d.Nome, (& $gb $d.Tamanho), (& $gb $d.Ganho), $extra, $d.Caminho.Substring(0, 2)) "INFO"
    }

    # Limpezas opcionais, so no disco do Docker.
    $dk = $discos | Where-Object { $_.Tipo -eq 'docker' }
    $versoes = @(); $imagens = $null; $opcional = [long]0
    if ($dk) {
        $versoes = @(Get-VersoesVsCode)
        $imagens = Get-ImagensSemContainer
        if ($versoes -or $imagens.Lista) { Write-Host "`
--- Limpezas opcionais (so se voce aceitar) ---" -ForegroundColor White }
        if ($versoes) {
            $tv = [long]($versoes | Measure-Object Tamanho -Sum).Sum
            Write-Log ("VS Code Server: {0} versoes antigas, mais {1}. As 2 mais recentes ficam; o VS Code baixa outra se precisar." -f $versoes.Count, (& $gb $tv)) "INFO"
            if (Test-VsCodeEmUso) { Write-Log "VS Code Server: ha um dev container ligado; feche-o para poder limpar." "WARN"; $versoes = @() }
            else { $opcional += $tv }
        }
        if ($imagens.Lista) {
            Write-Log ("Imagens sem container: {0}, mais ate {1}. Tamanho de cada uma (parte pode ser compartilhada):" -f $imagens.Lista.Count, (& $gb $imagens.Ganho)) "INFO"
            $linhas = $imagens.Lista | ForEach-Object {
                "  {0,8:N2} GB  {1}" -f ($_.Tamanho / 1GB), ($_.Refs -join ', ' -replace '^sha256:(.{12}).*', 'sem nome ($1)')
            }
            $linhas | ForEach-Object { Write-Host $_ }
            Add-Content -Path $LogFile -Value ($linhas -join "`r`n") -Encoding UTF8
            Write-Host "  Imagens publicas podem ser baixadas de novo. As construidas aqui teriam de ser refeitas." -ForegroundColor Yellow
            $opcional += $imagens.Ganho
        }
        if ($Simular) {
            if ($opcional) { Write-Log ("Docker com todas as limpezas opcionais: ganho de ate {0}. A manutencao completa pergunta sobre cada uma." -f (& $gb ($dk.Ganho + $opcional))) "INFO" }
        } else {
            if ($versoes) {
                if (Read-SimNao ("Apagar {0} versoes antigas do VS Code Server ({1})?" -f $versoes.Count, (& $gb $tv))) { $dk.Ganho += $tv } else { $versoes = @() }
            }
            if ($imagens.Lista) {
                if (Read-SimNao ("Apagar as {0} imagens sem container listadas acima (ate {1})?" -f $imagens.Lista.Count, (& $gb $imagens.Ganho))) { $dk.Ganho += $imagens.Ganho } else { $imagens = $null }
            }
        }
    }

    $alvos = @($discos | Where-Object { $_.Ganho -ge $MinimoGB * 1GB })
    if (-not $alvos) { Write-Log "Nenhum disco recupera $MinimoGB GB ou mais$(if ($Simular -and $opcional) { ' sem as limpezas opcionais' }). Nada foi desligado nem alterado." "OK"; return }

    if ($alvos.Tipo -notcontains 'docker' -and ($versoes -or $imagens.Lista)) {
        Write-Log "Docker abaixo do minimo de $MinimoGB GB: as limpezas opcionais dele nao serao feitas." "WARN"
        $versoes = @(); $imagens = $null
    }

    $ativos = @()
    if ($docker) {
        $ativos = Get-ContainersAtivos
        if ($null -eq $ativos) { Write-Log "Nao foi possivel listar os containers. Nada foi alterado." "ERROR"; return }
    }

    Write-Host "`n--- O que sera feito ---" -ForegroundColor White
    if ($alvos.Tipo -contains 'docker') {
        $q = if ($Simular) { ', se voce aceitar' } else { '' }
        Write-Host "  - Apagar o cache de build do Docker sem uso."
        if ($versoes) { Write-Host "  - Apagar $($versoes.Count) versoes antigas do VS Code Server$q." }
        if ($imagens.Lista) { Write-Host "  - Apagar $($imagens.Lista.Count) imagens sem container$q." }
    }
    Write-Host "  - Fechar o Docker e o WSL: terminais do Linux, VS Code remoto e Claude serao encerrados."
    Write-Host "  - Compactar: $($alvos.Nome -join ', '). Pode demorar; nao desligue o computador."
    Write-Host "  - Reabrir o Docker e religar os containers ativos: $(if ($ativos) { $ativos -join ', ' } else { 'nenhum' })."
    Write-Host "`n--- O que NAO sera alterado ---" -ForegroundColor White
    Write-Host "  - Containers, bancos de dados e demais dados dos volumes$(if (-not $versoes) { ', inclusive o VS Code Server' })."
    Write-Host "  - Imagens $(if ($imagens.Lista) { 'usadas por algum container, ligado ou parado' } else { 'do Docker' })."
    Write-Host "  - Configuracoes: limites de memoria, de log e de cache apontados no diagnostico."
    if ($Simular) { Write-Log "Simulacao: nada foi alterado." "OK"; return }
    if (-not (Confirm-Sim "Salve seu trabalho.")) { return }

    # Imagens antes do cache: ao sairem, liberam camadas que o cache ainda prendia.
    if ($imagens.Lista) { Remove-Imagens $imagens.Lista }
    if ($versoes) { Remove-VersoesVsCode $versoes.Pasta }
    $alvos = @($alvos | Where-Object {
        if ($_.Tipo -eq 'docker') { (Invoke-BuildCachePrune) -and (Invoke-DockerFstrim) } else { Invoke-WslFstrim $_.Nome }
    })
    if (-not $alvos) { Write-Log "Nenhum disco pronto para compactar. O WSL nao foi desligado." "ERROR"; return }

    $feitos = @()
    Set-Suspensao -Permitir $false
    try {
        if (-not (Stop-Tudo)) { return }
        foreach ($d in $alvos) {
            if (-not (Test-VhdxLivre $d.Caminho)) { Write-Log "$($d.Nome): disco ainda em uso, pulado." "WARN"; continue }
            try {
                if (Invoke-DiskPartCompact -Path $d.Caminho) { $feitos += $d.Caminho }
                else { Write-Log "$($d.Nome): o diskpart nao concluiu." "ERROR" }
            }
            catch { Write-Log "$($d.Nome): falha na compactacao: $_" "ERROR" }
            finally { Dismount-Vhdx $d.Caminho }
        }
    } finally {
        Set-Suspensao -Permitir $true
        Restore-Containers $ativos
    }

    Show-Diagnostico
    Write-Host "`n--- Antes e depois ---" -ForegroundColor Green
    foreach ($d in $alvos) {
        if ($feitos -notcontains $d.Caminho) { Write-Log "$($d.Nome): NAO compactado; veja os erros acima." "ERROR"; continue }
        $novo = (Get-Item -LiteralPath $d.Caminho).Length
        Write-Log ("{0}: {1} -> {2}, liberado {3} em {4}" -f $d.Nome, (& $gb $d.Tamanho), (& $gb $novo), (& $gb ($d.Tamanho - $novo)), $d.Caminho.Substring(0, 2)) "OK"
    }
}

function Invoke-LimpezaCache {
    if (-not (Test-Requisitos)) { return }
    if (-not (Start-DockerDesktop)) { Write-Log "O Docker nao respondeu. Nada foi alterado." "ERROR"; return }
    $c = Get-CacheRecuperavel
    if ($c -le 0) { Write-Log "Nao ha cache de build a recuperar. Nada foi alterado." "OK"; return }
    Write-Log ("Cache de build recuperavel: {0:N1} GB. Volumes, imagens e containers ficam." -f ($c / 1GB)) "INFO"
    if (-not (Confirm-Sim "O proximo build sera mais lento.")) { return }
    if (Invoke-BuildCachePrune) {
        Write-Host "O espaco ja pode ser reutilizado pelo Docker. Para devolve-lo ao Windows, use a manutencao completa." -ForegroundColor Yellow
    }
}

function Show-MenuAvancado {
    do {
        Write-Host "`n========== FERRAMENTAS AVANCADAS ==========" -ForegroundColor DarkCyan
        Write-Host "  [1] Ver status atual (VHDX, WSL e Docker df)"
        Write-Host "  [2] Limpar apenas cache de build"
        Write-Host "  [3] Limpeza completa (imagens/conteineres parados)"
        Write-Host "  [4] Limpeza completa INCLUINDO volumes (apaga bancos de dados)" -ForegroundColor Red
        Write-Host "  [5] Executar fstrim em /var/lib/docker"
        Write-Host "  [6] Desligar WSL e compactar VHDX (DiskPart)"
        Write-Host "  [7] Fluxo manual (fstrim + shutdown + DiskPart)"
        Write-Host "  [0] Voltar"

        $option = Read-Host "Escolha uma opcao"
        Write-Log "Opcao avancada selecionada: $option" "INFO"
        if ($option -in '6', '7') {
            # Confere antes: sem administrador, o WSL seria desligado e o diskpart falharia.
            if (-not (Test-IsAdmin)) { Write-Log "Esta opcao precisa de administrador. Nada foi alterado." "ERROR"; continue }
            if (-not (Confirm-Sim "O Docker e o WSL serao desligados. Salve seu trabalho.")) { continue }
        }

        switch ($option) {
            "1" { Show-CurrentStatus }
            "2" { if (Confirm-Sim "Apaga o cache de build sem uso. O proximo build sera mais lento.") { Invoke-BuildCachePrune | Out-Null } }
            "3" { if (Confirm-Sim "Apaga containers parados e imagens sem uso.") { Invoke-SystemPrune } }
            "4" { Invoke-SystemPrune -IncludeVolumes }
            "5" { if (Confirm-Sim "Usa um container privilegiado temporario. Nenhum dado e apagado.") { Invoke-DockerFstrim | Out-Null } }
            "6" {
                Stop-DockerAndWsl
                Invoke-DiskPartCompact | Out-Null
            }
            "7" {
                $askPrune = Read-Host "Deseja executar 'docker system prune -a' antes (sem remover volumes)? [S/N]"
                if ($askPrune -eq "S") { Invoke-SystemPrune }
                Invoke-DockerFstrim | Out-Null
                Stop-DockerAndWsl
                Invoke-DiskPartCompact | Out-Null
            }
            "0" { }
            default { Write-Host "Opcao invalida." -ForegroundColor Yellow }
        }
    } while ($option -ne "0")
}

function Show-MenuPrincipal {
    # Sem opcao 4 de proposito: nas ferramentas avancadas, 4 apaga volumes.
    do {
        Write-Host "`n=============================================" -ForegroundColor DarkCyan
        Write-Host "   MANUTENCAO DO DOCKER E DO WSL" -ForegroundColor Cyan
        Write-Host "=============================================" -ForegroundColor DarkCyan
        Write-Host "  [1] Analisar e ver o ganho estimado (nao altera nada; comece por aqui)"
        Write-Host "  [2] Manutencao completa: limpar cache, compactar e reabrir o Docker"
        Write-Host "  [3] Limpar so o cache de build (nao desliga nada)"
        Write-Host "  [A] Ferramentas avancadas"
        Write-Host "  [0] Sair"
        Write-Host "---------------------------------------------" -ForegroundColor DarkCyan
        Write-Host "Log: $LogFile" -ForegroundColor DarkGray

        $option = "$(Read-Host "Escolha uma opcao")".Trim()
        Write-Log "Opcao selecionada: $option" "INFO"
        switch ($option) {
            "1" { Invoke-FluxoCompleto -Simular -Perguntar -MinimoGB $MinimoGB }
            "2" {
                if (Test-IsAdmin) { Invoke-FluxoCompleto -MinimoGB $MinimoGB }
                elseif (Start-Elevado '-Completo') { return }
            }
            "3" { Invoke-LimpezaCache }
            "A" {
                if (Test-IsAdmin) { Show-MenuAvancado }
                elseif (Start-Elevado '-Avancado') { return }
            }
            "0" { Write-Log "Encerrado pelo usuario." "INFO" }
            default { Write-Host "Opcao invalida." -ForegroundColor Yellow }
        }
    } while ($option -ne "0")
}

# ========================
# Inicio
# ========================
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$env:WSL_UTF8 = '1'

if ($Simular) {
    Invoke-FluxoCompleto -Simular -AbrirDocker:$AbrirDocker -MinimoGB $MinimoGB
    Write-Host "Log: $LogFile" -ForegroundColor DarkGray
} elseif ($Completo) {
    if (-not (Test-IsAdmin)) { if (Start-Elevado '-Completo') { exit 0 } else { exit 1 } }
    Invoke-FluxoCompleto -MinimoGB $MinimoGB
    Write-Host "Log: $LogFile" -ForegroundColor DarkGray
    Read-Host "ENTER para fechar" | Out-Null
} elseif ($Avancado) {
    Show-MenuAvancado
} else {
    Show-MenuPrincipal
}
exit 0
