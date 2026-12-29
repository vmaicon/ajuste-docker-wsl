#!/usr/bin/env bash
# Diagnostico do Docker Desktop com WSL 2. Nao altera configuracoes nem dados.
# Uso: diagnostico.sh [--iniciar-docker]
#   --iniciar-docker  abre o Docker Desktop, se estiver desligado, e espera ele responder.
#                     Containers com reinicio automatico voltam a rodar.
# Saida: 0 = sem problemas, 1 = ha pontos de atencao, 2 = ha algo critico, 64 = opcao invalida.
# Limites ajustaveis por variavel de ambiente:
C_CRITICO_GB=${C_CRITICO_GB:-20}
C_ATENCAO_GB=${C_ATENCAO_GB:-50}
VOLUME_GRANDE_GB=${VOLUME_GRANDE_GB:-5}
RECUPERAVEL_GB=${RECUPERAVEL_GB:-5}
CACHE_MAX_GB=${CACHE_MAX_GB:-10}
VSCODE_MAX=${VSCODE_MAX:-2}
DOCKER_ESPERA_S=${DOCKER_ESPERA_S:-180} # tempo maximo para o Docker abrir
# Imagens ja baixadas que servem para medir o uso interno; nada e baixado.
IMAGENS_MEDICAO=${IMAGENS_MEDICAO:-alpine:3 alpine:latest busybox:latest caddy:2-alpine nginx:alpine postgres:latest mariadb:11 debian:latest ubuntu:latest}

iniciar=0
case "${1:-}" in
  '') ;;
  --iniciar-docker) iniciar=1 ;;
  *) echo "Uso: $0 [--iniciar-docker]" >&2; exit 64 ;;
esac

export LC_ALL=C
nivel=0
ok()      { echo "[OK]      $*"; }
info()    { echo "[INFO]    $*"; }
pulados=0
pulado()  { echo "[PULADO]  $*"; pulados=$((pulados+1)); }
atencao() { echo "[ATENCAO] $*"; [ "$nivel" -lt 1 ] && nivel=1; return 0; }
critico() { echo "[CRITICO] $*"; nivel=2; }
secao()   { echo; echo "== $* =="; }
gb()      { awk -v b="$1" 'BEGIN{printf "%.1f", b/1073741824}'; }
maior()   { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a>b)}'; }

T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT

docker_responde() { hash -r; timeout 15 docker info >/dev/null 2>&1; }
iniciar_docker() {
  docker_responde && { ok "Docker ja estava ligado"; return; }
  local ini=$SECONDS saida
  info "Docker desligado; abrindo o Docker Desktop (ate $DOCKER_ESPERA_S s)..."
  # Pelo Windows: com o Docker fechado, o comando docker pode nao existir no Linux.
  saida=$(timeout "$DOCKER_ESPERA_S" powershell.exe -NoProfile -Command \
    "docker desktop start --timeout $DOCKER_ESPERA_S 2>&1 | Out-String; exit \$LASTEXITCODE" 2>&1 </dev/null | tr -d '\r' | grep -v '^[[:space:]]*$' | tail -1)
  # O Windows avisa antes de a integracao com esta distribuicao ficar pronta.
  while ! docker_responde; do
    if [ $((SECONDS-ini)) -ge "$DOCKER_ESPERA_S" ]; then
      atencao "O Docker nao respondeu em $((SECONDS-ini)) s${saida:+; ultima mensagem: $saida}"; return
    fi
    sleep 3
  done
  ok "Docker aberto em $((SECONDS-ini)) s"
}
if [ "$iniciar" = 1 ]; then secao "Inicio do Docker"; iniciar_docker; fi

# Coletas lentas em paralelo, cada uma com tempo limite.
timeout 30 powershell.exe -NoProfile -Command '
  [Console]::OutputEncoding=[Text.Encoding]::UTF8 # perfis com acento
  $c=Get-CimInstance Win32_ComputerSystem; $o=Get-CimInstance Win32_OperatingSystem
  "TOTAL_MB="+[int]($c.TotalPhysicalMemory/1MB)
  "LIVRE_MB="+[int]($o.FreePhysicalMemory/1KB)
  "CPUS="+$c.NumberOfLogicalProcessors
  "PERFIL="+$env:USERPROFILE
  # Pasta real do Docker: o usuario pode te-la movido para outra unidade.
  $b=Get-ChildItem HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss -EA SilentlyContinue | Get-ItemProperty |
    Where-Object DistributionName -eq "docker-desktop" | Select-Object -First 1 -ExpandProperty BasePath
  if($b){"DOCKER_DIR="+(Split-Path ($b -replace "^\\\\\?\\",""))}
  $d=Get-ChildItem HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss -EA SilentlyContinue | Get-ItemProperty |
    Where-Object DistributionName -eq "'"${WSL_DISTRO_NAME:-}"'" | Select-Object -First 1
  if($d){"DISTRO_VHDX="+(Join-Path ($d.BasePath -replace "^\\\\\?\\","") $(if($d.VhdFileName){$d.VhdFileName}else{"ext4.vhdx"}))}' 2>/dev/null </dev/null | tr -d '\r' > "$T/win" &
(
  timeout 45 docker info --format 'LOG={{.LoggingDriver}}' > "$T/info" 2>/dev/null || exit 0
  touch "$T/docker_ok"
  ( # A API mede so os volumes; o comando mede tudo e pode passar do tempo limite.
    curl -sf --max-time 40 --unix-socket /var/run/docker.sock 'http://localhost/system/df?type=volume' 2>/dev/null |
      grep -oE '"Name":"[^"]*"|"UsageData":\{[^}]*\}' |
      awk -F'"' '$2=="Name"{n=$4} $2=="UsageData"{t=$0; sub(/.*"Size":/,"",t); if(n!="") printf "%s %.2fGB\n",n,t/1e9; n=""}' | sort -u > "$T/vols"
    [ -s "$T/vols" ] || timeout 40 docker system df -v --format '{{range .Volumes}}{{println .Name .Size}}{{end}}' > "$T/vols" 2>/dev/null
  ) &
  # Limite de cache que esta valendo; o daemon.json pode ter sido mudado sem efeito.
  timeout 20 docker buildx inspect default 2>/dev/null |
    awk '/Reserved Space:/{v=$3+0; if($3~/TiB/)v*=1024; else if($3!~/GiB/)v=0; if(v>m)m=v} END{if(m)printf "CACHE_GB=%.0f\n",m}' > "$T/cache" &
  ids=$(docker ps -aq)
  # shellcheck disable=SC2086
  [ -n "$ids" ] && docker inspect -f '{{.State.Running}}|{{.Name}}|{{.HostConfig.Memory}}|{{.State.OOMKilled}}|{{index .HostConfig.LogConfig.Config "max-size"}}|{{.HostConfig.LogConfig.Type}}' $ids > "$T/cont" 2>/dev/null &
  img=""
  for i in $IMAGENS_MEDICAO; do docker image inspect "$i" >/dev/null 2>&1 && { img=$i; break; }; done
  if [ -n "$img" ]; then
    m=(); docker volume inspect vscode >/dev/null 2>&1 && m=(-v vscode:/v:ro)
    timeout 40 docker run --rm --pull never --network none --entrypoint sh "${m[@]}" "$img" -c '
      echo "USADO_KB=$(df -Pk / | tail -1 | tr -s " " | cut -d" " -f3)"
      [ -d /v/vscode-server/bin ] && echo "VSCODE=$(find /v/vscode-server/bin -mindepth 2 -maxdepth 2 -type d | wc -l)" &&
        echo "VSCODE_KB=$(cd /v/vscode-server/bin && for a in *; do for d in $(ls -t "$a" | tail -n +$(($1+1))); do du -sk "$a/$d"; done; done | awk "{s+=\$1} END {print s+0}")"' x "$VSCODE_MAX" > "$T/disco" 2>/dev/null &
  fi
  wait
) &
wait

val() { sed -n "s/^$2=//p" "$T/$1" 2>/dev/null | head -1; }
perfil=$(val win PERFIL); casa=""
[ -n "$perfil" ] && casa=$(wslpath -u "$perfil" 2>/dev/null)
cfg="$casa/.wslconfig"
mem_kb=$(awk '/^MemTotal/{print $2}' /proc/meminfo)
swap_kb=$(awk '/^SwapTotal/{print $2}' /proc/meminfo)

secao "Memoria e CPU"
total=$(val win TOTAL_MB)
if [ -n "$total" ]; then
  pct=$(( mem_kb / 1024 * 100 / total ))
  info "Windows: $((total/1024)) GB de RAM, $(val win LIVRE_MB) MB livres, $(val win CPUS) processadores logicos"
  msg="WSL usa ate $((mem_kb/1024)) MB (${pct}% da RAM) e $(nproc) processadores"
  if [ "$pct" -gt 65 ]; then atencao "$msg; sobra pouco para o Windows"; else ok "$msg"; fi
else
  pulado "Recursos do Windows: powershell.exe nao respondeu"
fi
if [ "$swap_kb" -eq 0 ]; then
  atencao "Swap desligado: se a memoria acabar, processos serao encerrados"
else
  ok "Swap ativo: $((swap_kb/1024)) MB"
fi
if [ -n "$casa" ] && [ -f "$cfg" ]; then
  info ".wslconfig: $(tr -d '\r' < "$cfg" | grep -vE '^[[:space:]]*(#|$)' | tr '\n' ' ')"
  grep -qiE '^[[:space:]]*swapFile[[:space:]]*=.*%' "$cfg" &&
    atencao ".wslconfig: swapFile usa variavel (%...%); o WSL exige caminho absoluto"
elif [ -n "$casa" ]; then
  info "Sem .wslconfig: valem os padroes do WSL"
else
  pulado ".wslconfig: perfil do Windows nao localizado"
fi
if nucleo=$(dmesg 2>/dev/null); then
  n=$(grep -ciE 'out of memory|oom-kill' <<<"$nucleo")
  if [ "$n" -gt 0 ]; then critico "$n registros de falta de memoria desde o boot"
  else ok "Sem falta de memoria desde o boot ($(uptime -p))"; fi
else
  pulado "Registros de falta de memoria: sem acesso ao dmesg"
fi

secao "Disco"
if livre=$(df -PB1 /mnt/c 2>/dev/null | awk 'NR==2{print $4}') && [ -n "$livre" ]; then
  l=$(gb "$livre")
  if maior "$C_CRITICO_GB" "$l"; then critico "C: com $l GB livres (minimo: $C_CRITICO_GB)"
  elif maior "$C_ATENCAO_GB" "$l"; then atencao "C: com $l GB livres (desejado: $C_ATENCAO_GB)"
  else ok "C: com $l GB livres"; fi
else
  pulado "C: nao esta montado em /mnt/c"
fi
vhdx() { # nome, arquivo, bytes usados dentro dele
  local tam rec; tam=$(stat -c %s "$2" 2>/dev/null) || { pulado "$1: arquivo vhdx nao encontrado"; return; }
  [ -n "$3" ] || { info "$1: vhdx de $(gb "$tam") GB (uso interno nao medido)"; return; }
  rec=$(gb $((tam - $3)))
  if maior "$rec" "$RECUPERAVEL_GB"; then atencao "$1: vhdx de $(gb "$tam") GB com $(gb "$3") GB usados; compactar recupera ate $rec GB"
  else ok "$1: vhdx de $(gb "$tam") GB com $(gb "$3") GB usados; compactar traria pouco"; fi
}
if [ -n "$casa" ]; then
  uk=$(val disco USADO_KB)
  dv="$casa/AppData/Local/Docker/wsl/disk/docker_data.vhdx"
  dd=$(val win DOCKER_DIR)
  if [ -n "$dd" ]; then
    alt="$(wslpath -u "$dd" 2>/dev/null)/disk/docker_data.vhdx"
    [ -f "$alt" ] && dv=$alt
  fi
  un=""; [[ $dv =~ ^/mnt/([a-z])/ ]] && un=${BASH_REMATCH[1]^^}
  vhdx "Docker${un:+ (em $un:)}" "$dv" "${uk:+$((uk*1024))}"
  [ -f "$dv" ] && [ -n "$un" ] && [ "$un" != C ] &&
    info "Disco do Docker fora do C: compactar libera espaco em $un:, nao no C:"
  vd=$(val win DISTRO_VHDX)
  vhdx "Distribuicao ${WSL_DISTRO_NAME:-WSL}" "${vd:+$(wslpath -u "$vd" 2>/dev/null)}" "$(df -PB1 / | awk 'NR==2{print $3}')"
else
  pulado "Discos vhdx: perfil do Windows nao localizado"
fi

secao "Docker"
dj="$casa/.docker/daemon.json"
if [ -z "$casa" ]; then
  pulado "daemon.json: perfil do Windows nao localizado"
else
  if grep -q '"max-size"' "$dj" 2>/dev/null; then ok "daemon.json limita o tamanho dos logs"
  elif [ ! -e "$T/docker_ok" ]; then pulado "Limite de log: daemon.json sem max-size e o Docker nao informou o driver"
  elif [ "$(val info LOG)" = local ]; then ok "Logs com rotacao automatica (driver local)"
  else atencao "daemon.json sem limite de log (log-opts max-size)"; fi
  c=$(sed -nE 's/.*"defaultKeepStorage"[^"]*"([0-9]+) *GB".*/\1/p' "$dj" 2>/dev/null | head -1)
  cv=$(val cache CACHE_GB)
  if [ -n "$cv" ] && [ -n "$c" ] && [ "$cv" -gt "$c" ]; then
    atencao "Cache de build: o daemon.json diz $c GB, mas valem $cv GB; ajuste em Docker Desktop > Settings > Docker Engine"
  elif [ -n "$cv" ] && [ "$cv" -gt "$CACHE_MAX_GB" ]; then atencao "Cache de build pode chegar a $cv GB, valor em vigor (desejado: $CACHE_MAX_GB)"
  elif [ -n "$cv" ]; then ok "Cache de build limitado a $cv GB (valor em vigor)"
  elif [ -z "$c" ]; then info "Cache de build: sem limite em GB no daemon.json"
  elif [ "$c" -gt "$CACHE_MAX_GB" ]; then atencao "Cache de build pode chegar a $c GB (desejado: $CACHE_MAX_GB)"
  else info "Cache de build: $c GB no daemon.json; o valor em vigor nao foi conferido"; fi
fi
if [ ! -e "$T/docker_ok" ]; then
  pulado "Containers e volumes: o Docker nao respondeu; para abri-lo, rode de novo com --iniciar-docker"
else
  if [ -s "$T/cont" ]; then
    parados=0; p_mem=0; p_log=0
    while IFS='|' read -r roda nome mem oom log tipo; do
      [ "$oom" = true ] && critico "Container ${nome#/}: encerrado por falta de memoria"
      if [ "$roda" != true ]; then # parados: so contagem, sem uma linha para cada
        parados=$((parados+1))
        [ "$mem" = 0 ] && p_mem=$((p_mem+1))
        [ "$tipo" = json-file ] && [ -z "$log" ] && p_log=$((p_log+1))
        continue
      fi
      [ "$mem" = 0 ] && atencao "Container ${nome#/}: sem limite de memoria"
      [ "$tipo" = json-file ] && [ -z "$log" ] && atencao "Container ${nome#/}: sem limite de log"
    done < "$T/cont"
    [ "$parados" -gt 0 ] && info "$parados containers parados: $p_mem sem limite de memoria, $p_log sem limite de log"
  elif [ -n "$(docker ps -aq)" ]; then pulado "Containers: falha ao inspecionar"
  else info "Nenhum container criado; limites de memoria nao avaliados"; fi
  if [ -s "$T/vols" ]; then
    while read -r nome tam; do
      [ -n "$nome" ] || continue
      g=$(awk -v s="$tam" 'BEGIN{n=s+0; if(s~/TB/)n*=1000; else if(s~/MB/)n/=1000; else if(s!~/GB/)n=0; printf "%.1f",n}')
      maior "$g" "$VOLUME_GRANDE_GB" && info "Volume grande: $nome, $g GB"
    done < "$T/vols"
  else pulado "Volumes: nenhum listado ou consulta sem resposta"; fi
  v=$(val disco VSCODE)
  if [ ! -s "$T/disco" ]; then pulado "Uso interno e volume vscode: nenhuma imagem de IMAGENS_MEDICAO disponivel ou sem resposta"
  elif [ -n "$v" ] && [ "$v" -gt "$VSCODE_MAX" ]; then atencao "Volume vscode: $v versoes do VS Code Server (manter $VSCODE_MAX); apagar as antigas libera $(awk -v k="$(val disco VSCODE_KB)" 'BEGIN{printf "%.1f", k/1048576}') GB"
  elif [ -n "$v" ]; then ok "Volume vscode: $v versao(oes) do VS Code Server"; fi
fi

# O atalho usa uma copia propria dos scripts, que a atualizacao da skill ou do plugin nao troca.
aqui=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
inst="$casa/docker-manutencao"
if [ -n "$casa" ] && [ -f "$inst/Compactar-Docker.ps1" ] && [ -f "$aqui/Compactar-Docker.ps1" ]; then
  secao "Atalho do Windows"
  if cmp -s "$aqui/Compactar-Docker.ps1" "$inst/Compactar-Docker.ps1" && cmp -s "$aqui/diagnostico.sh" "$inst/diagnostico.sh"; then
    ok "O atalho usa a mesma versao destes scripts"
  else
    atencao "O atalho usa scripts diferentes destes; rode o instalador de novo para igualar"
  fi
fi

secao "Resultado"
case $nivel in 0) echo "Sem problemas.";; 1) echo "Ha pontos de atencao.";; *) echo "Ha itens criticos.";; esac
[ "$pulados" -gt 0 ] && echo "Itens nao verificados: $pulados (linhas [PULADO])."
exit "$nivel"
