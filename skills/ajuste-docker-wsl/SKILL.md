---
name: ajuste-docker-wsl
description: Diagnostica e ajusta os recursos do Docker Desktop com WSL 2 em máquinas Windows (disco C:, discos vhdx, memória, swap, logs, cache de build, volumes). Use quando o usuário pedir para conferir ou ajustar as configurações do Docker ou do WSL, quando o Docker parar, travar ou ficar sem espaço ou memória, ou quando quiser liberar espaço no C: ocupado pelo Docker.
---

# Ajuste do Docker e do WSL

1. Rode o diagnóstico, com limite de 5 minutos para o comando. Ele não altera configurações nem dados e abre o
   Docker Desktop se estiver desligado:

   ```bash
   bash "${CLAUDE_SKILL_DIR}/scripts/diagnostico.sh" --iniciar-docker
   ```

   Se o Docker precisou ser aberto, avise: containers com reinício automático voltaram a rodar. Se ele não abriu, mostre a
   mensagem e siga com o que foi medido. Sem a opção, o Docker fica como está.

   Código de saída: 0 sem problemas, 1 com pontos de atenção, 2 com algo crítico.
   Linhas `[PULADO]` não foram verificadas: diga isso ao usuário, não as conte como aprovadas.

2. Apresente os achados do mais grave ao menos grave, com os números medidos agora.
   Os valores de `references/plano-de-ajuste.md` são pontos de partida: adapte à memória e aos processadores medidos.

3. Leia `references/plano-de-ajuste.md` e proponha apenas as etapas que os achados justificam.

4. Peça autorização antes de editar configurações, apagar dados ou desligar o WSL.
   Não edite o `daemon.json`: com o Docker aberto, a mudança pode ser desfeita. Passe ao usuário o caminho da tela
   (etapa 4 do plano) e depois confira o valor em vigor pelo diagnóstico.

5. Se o usuário quiser compactar, ofereça o fluxo único. Instale o atalho e, se quiser, mostre a prévia, que não altera nada:

   ```bash
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "${CLAUDE_SKILL_DIR}/scripts/Instalar.ps1")" -SemSkill
   powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '& "$env:USERPROFILE\docker-manutencao\Compactar-Docker.ps1" -Simular -AbrirDocker'
   ```

   Quem inicia o fluxo é o usuário, pelo atalho "Manutencao do Docker" na Área de Trabalho, opção 2 do menu. Não o execute você:
   ele desliga o WSL e encerra esta sessão. Depois, leia o log mais recente em `docker-manutencao\logs`, no perfil do Windows.

6. Se o diagnóstico avisar que o atalho do Windows usa scripts diferentes, ofereça reinstalá-lo com o primeiro comando
   da etapa 5. Isso troca só os scripts em `docker-manutencao` e o atalho; os logs ficam.

## Limites

- Não apague imagens por conta própria: as construídas na máquina podem não ter como voltar. A opção 2 do menu
  lista as que não têm container e pergunta ao usuário.
- Nunca use `docker volume prune`, `docker system prune --volumes` nem a opção 4 das
  ferramentas avançadas do `Compactar-Docker.ps1`. Há bancos em volumes sem container, que o Docker considera "não usados".
- Nunca apague um volume de banco de dados sem pedido expresso e backup.
- Não rode `wsl --shutdown` por conta própria: ele encerra esta sessão e todos os containers.
