# Plano de ajuste do Docker e do WSL

Problemas comuns que este plano corrige:

- O `C:` enche porque os discos virtuais crescem e não encolhem sozinhos.
- O swap fica em 0 quando `swapFile` usa `%USERPROFILE%`: o WSL exige um caminho absoluto.
- Logs de containers sem limite de tamanho.
- Versões antigas do VS Code Server acumuladas no volume `vscode`.
- Containers sem limite de memória.

## Sumário

- Valores desejados
- Etapa 1: diagnóstico
- Etapa 2: backup das configurações
- Etapa 3: `.wslconfig` (memória, processadores e swap)
- Etapa 4: cache de build e logs, pela tela do Docker
- Etapa 5: versões antigas do VS Code Server
- Etapa 6: compactação do disco do Docker
- Etapa 7: limites de memória nos projetos
- Etapa 8: conferência
- Como desfazer

## Valores desejados

| Item | Valor | Motivo |
|---|---|---|
| `memory` | Metade da RAM | Mais que isso sufoca o Windows |
| `processors` | Metade dos processadores lógicos | Deixa folga para o Windows |
| `swap` | 4 GB, sem `swapFile` | Folga para picos, no caminho padrão do WSL |
| Logs | 3 arquivos de 10 MB por container | Impede que um log encha o disco |
| Cache de build | 10 GB | Suficiente para a maioria dos projetos |
| Livre no `C:` | 50 GB ou mais | Os vhdx podem crescer até 1 TB e não respeitam o tamanho do `C:` |

## Etapa 1: diagnóstico

Na pasta deste pacote:

```bash
bash scripts/diagnostico.sh --iniciar-docker
```

A opção abre o Docker Desktop se ele estiver desligado. Execute só as etapas que o resultado justificar.

## Etapa 2: backup das configurações

```bash
W=$(wslpath "$(powershell.exe -NoProfile -Command '$env:USERPROFILE' | tr -d '\r')")
D=$(date +%Y%m%d-%H%M%S)
[ -f "$W/.wslconfig" ] && cp "$W/.wslconfig" "$W/.wslconfig.bak-$D"
[ -f "$W/.docker/daemon.json" ] && cp "$W/.docker/daemon.json" "$W/.docker/daemon.json.bak-$D"
```

## Etapa 3: `%USERPROFILE%\.wslconfig`

Exemplo para 16 GB de RAM e 8 processadores; ajuste à sua máquina:

```ini
[wsl2]
memory=8GB
processors=4
swap=4GB
```

Preserve outras chaves que existirem. Só vale depois de `wsl --shutdown`.

## Etapa 4: cache de build e logs, pela tela do Docker

**Não edite o `daemon.json` por fora.** Com o Docker Desktop aberto, a edição pode ser desfeita sem aviso: o arquivo
volta ao valor antigo e o limite nunca entra em vigor. Quem faz a mudança é o usuário:

1. Abra **Docker Desktop > Settings > Docker Engine**.
2. No JSON que aparece, altere só estas chaves e preserve as outras:

   ```json
   {
     "builder": { "gc": { "defaultKeepStorage": "10GB", "enabled": true } },
     "log-driver": "json-file",
     "log-opts": { "max-size": "10m", "max-file": "3" }
   }
   ```

   Se o diagnóstico mostrar "driver local", não inclua `log-driver` nem `log-opts`: os logs já têm limite.
3. Clique em **Apply**. O Docker reinicia e derruba os containers por instantes; só voltam sozinhos os que têm
   reinício automático.
4. Confira o que está valendo, não o arquivo. O diagnóstico mostra "valor em vigor", ou rode:

   ```bash
   docker buildx inspect default | grep "Reserved Space"
   ```

O limite de log só vale para containers criados depois da mudança.

## Etapa 5: versões antigas do VS Code Server

A opção **2** do atalho oferece esta limpeza e já compacta o disco. Para fazer só ela, à mão:

Feche os dev containers. Liste o que sairia, mantendo as duas versões mais recentes:

```bash
docker run --rm --network none -v vscode:/v:ro alpine:3 sh -c \
  'cd /v/vscode-server/bin/linux-x64 && ls -t | tail -n +3'
```

Mostre a lista ao usuário e, **só com autorização**, apague:

```bash
docker run --rm --network none -v vscode:/v alpine:3 sh -c \
  'cd /v/vscode-server/bin/linux-x64 && ls -t | tail -n +3 | while read -r d; do rm -rf -- "./$d"; done'
```

O VS Code baixa de novo a versão de que precisar.

## Etapa 6: compactação do disco do Docker

Apagar dados no Docker pode não devolver espaço ao Windows; a compactação devolve, na unidade em que o
disco está. O diagnóstico informa essa unidade: se não for o `C:`, compactar não libera espaço no `C:`. Quem executa é o usuário.

**Recomendado:** o atalho **Manutencao do Docker**, criado pelo `Instalar.cmd`. A opção **1** mostra o ganho sem
alterar nada; a **2** faz tudo com uma confirmação e também apaga o cache de build sem uso.

**Manual**, com as ferramentas avançadas do `Compactar-Docker.ps1` (na pasta `scripts/` desta skill):

1. Copie o script para o `C:`, por exemplo `%USERPROFILE%\docker-manutencao`. Dentro do Linux, o log
   pode falhar ou religar o WSL durante a compactação.
2. Salve tudo, feche o VS Code e deixe o Docker Desktop aberto, porque o `fstrim` precisa dele.
3. Abra o PowerShell como Administrador, com o seu próprio usuário do Windows, e rode:
   `powershell -ExecutionPolicy Bypass -File $env:USERPROFILE\docker-manutencao\Compactar-Docker.ps1`
4. Escolha **A**, depois **7**, confirme com `SIM` e responda **N** para o `system prune`.
5. Se o `fstrim` falhar, interrompa com Ctrl+C antes de fechar o Docker.
6. Feche o Docker por *Quit Docker Desktop* e tecle ENTER.
7. Selecione `disk\docker_data.vhdx`, não `main\ext4.vhdx`.

Nunca use a opção 4 das ferramentas avançadas. O fluxo inclui `wsl --shutdown`, que também ativa a etapa 3.
Sem a compactação, rode `wsl --shutdown` à parte e reabra o Docker Desktop.

## Etapa 7: limites de memória nos projetos

Altera o repositório de cada projeto, então combine antes com o usuário. Exemplo para uma
aplicação com banco; meça o uso real com `docker stats` antes de definir os valores:

```yaml
services:
  app:
    mem_limit: 1536m
  db:
    mem_limit: 2g
    shm_size: 256m
```

## Etapa 8: conferência

Rode o diagnóstico de novo. Esperado: swap de 4 GB ativo, logs com limite, cache de build em 10 GB e
mais espaço livre no `C:`. Suba um projeto e confirme que o banco abre.

## Como desfazer

- **`.wslconfig`:** copie o `.bak-*` da etapa 2 de volta e rode `wsl --shutdown`.
- **Docker:** abra o `daemon.json.bak-*`, cole o conteúdo em **Settings > Docker Engine** e clique em **Apply**.

As etapas 5 e 6 não têm
volta, mas a 5 só remove arquivos que o VS Code baixa de novo.
