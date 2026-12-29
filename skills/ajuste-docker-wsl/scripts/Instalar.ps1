<#
.SYNOPSIS
    Instala a manutencao do Docker neste usuario do Windows. Nao precisa de administrador nem do Claude.
.PARAMETER Skill
    Instala tambem a skill do Claude Code no WSL, sem perguntar.
.PARAMETER SemSkill
    Nao instala a skill e nao pergunta.
.PARAMETER Remover
    Apaga o atalho e os arquivos instalados. Mantem os logs e a skill.
#>
param([switch]$Skill, [switch]$SemSkill, [switch]$Remover)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$env:WSL_UTF8 = '1'
$arquivos = 'Compactar-Docker.ps1', 'diagnostico.sh'
$destino = Join-Path $env:USERPROFILE 'docker-manutencao'
$atalho = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Manutencao do Docker.lnk'

if ($Remover) {
    foreach ($f in @($atalho) + @($arquivos | ForEach-Object { Join-Path $destino $_ })) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; "Removido: $f" }
    }
    if ((Test-Path $destino) -and -not (Get-ChildItem $destino -Force)) { Remove-Item $destino }
    elseif (Test-Path $destino) { "Os logs continuam em $destino" }
    exit 0
}

foreach ($a in $arquivos) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $a))) {
        Write-Host "Falta o arquivo $a. Extraia o zip inteiro antes de instalar." -ForegroundColor Red; exit 1
    }
}

# Requisitos: avisa, mas instala; o proprio fluxo confere de novo antes de alterar algo.
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host "AVISO: Docker nao encontrado. Instale o Docker Desktop antes de usar." -ForegroundColor Yellow
} else {
    docker desktop version 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Host "AVISO: atualize o Docker Desktop; falta o comando 'docker desktop'." -ForegroundColor Yellow }
}

try {
    New-Item -ItemType Directory -Path $destino -Force -ErrorAction Stop | Out-Null
    foreach ($a in $arquivos) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $a) -Destination $destino -Force -ErrorAction Stop
        Unblock-File -LiteralPath (Join-Path $destino $a)
    }
    $l = (New-Object -ComObject WScript.Shell).CreateShortcut($atalho)
    $l.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $l.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$destino\Compactar-Docker.ps1`""
    $l.WorkingDirectory = $destino
    $l.IconLocation = "$env:SystemRoot\System32\cleanmgr.exe,0"
    $l.Save()
} catch { Write-Host "Falha na instalacao: $_" -ForegroundColor Red; exit 1 }
"Instalado em: $destino"
"Atalho criado: $atalho"

# Skill do Claude Code, opcional.
if (-not $SemSkill) {
    $chave = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    $padrao = (Get-ItemProperty $chave -ErrorAction SilentlyContinue).DefaultDistribution
    $distro = if ($padrao) { (Get-ItemProperty "$chave\$padrao" -ErrorAction SilentlyContinue).DistributionName }
    if ($distro -and $distro -notlike 'docker-desktop*') {
        $sh = "$(wsl.exe -d $distro -e wslpath -u ((Join-Path $PSScriptRoot 'instalar-skill.sh') -replace '\\', '/') 2>&1)".Trim()
        wsl.exe -d $distro -e sh $sh --tem-claude 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            if ($Skill -or (Read-Host "Claude Code encontrado em $distro. Instalar tambem a skill? [S/N]") -eq 'S') {
                wsl.exe -d $distro -e sh $sh
            }
        } elseif ($Skill) { Write-Host "Claude Code nao encontrado em $distro; skill nao instalada." -ForegroundColor Yellow }
    }
}
"Pronto. Use o atalho 'Manutencao do Docker' na Area de Trabalho."
exit 0
