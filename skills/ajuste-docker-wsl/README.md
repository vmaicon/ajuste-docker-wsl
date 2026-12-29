# Ajuste do Docker e do WSL

Mede o espaço, a memória e as configurações do Docker Desktop com WSL 2, aponta riscos e compacta os discos
virtuais, que crescem com o uso e não encolhem sozinhos.

**Não precisa do Claude.** Ele é opcional: explica os achados e ajuda nos ajustes.

## Requisitos

- Windows 10 ou 11.
- Docker Desktop com WSL 2, em versão que tenha o comando `docker desktop`.
- Sua conta do Windows precisa poder aprovar o aviso de administrador. Só a compactação usa isso.
- Uma distribuição Linux (Debian, Ubuntu ou outra) é opcional. Sem ela, o fluxo cuida só do disco do Docker.

## Instalação

1. Copie o `.zip` para a máquina e **extraia tudo**. Não abra os arquivos de dentro do zip.
2. Dê dois cliques em `Instalar.cmd`. Se o Windows mostrar o aviso do SmartScreen, clique em *Mais informações* e
   *Executar assim mesmo*, se você confia em quem enviou o pacote.
3. Se houver Claude Code na distribuição padrão, o instalador pergunta se instala também a skill.

O instalador cria o atalho **Manutencao do Docker** na Área de Trabalho e a pasta `%USERPROFILE%\docker-manutencao`.
Depois disso, a pasta extraída pode ser apagada.

- **Atualizar:** extraia o zip novo e rode `Instalar.cmd` de novo.
- **Remover:** na pasta extraída, abra um terminal e rode `.\Instalar.cmd -Remover`. Os logs e a skill são mantidos.

## Uso: o menu

Dê dois cliques no atalho **Manutencao do Docker**. Se o Docker estiver desligado, a opção `1` pergunta se pode
abri-lo, e as opções `2` e `3` o abrem sozinhas. Containers com reinício automático voltam a rodar junto.

| Opção | O que faz | Altera algo? | Pede administrador? |
|---|---|---|---|
| `1` | Analisa e mostra o ganho estimado. **Comece por aqui.** | Não | Não |
| `2` | Manutenção completa: limpa o cache, compacta e reabre o Docker | Sim, após confirmar | Sim |
| `3` | Limpa só o cache de build, sem desligar nada | Sim, após confirmar | Não |
| `A` | Ferramentas avançadas, para uso manual | Depende da opção | Sim |
| `0` | Sai | Não | Não |

As opções `2` e `A` continuam em outra janela, a de administrador, e a primeira se fecha.

Para confirmar, digite `SIM`, em maiúsculas ou minúsculas. `N` cancela; outra resposta faz a pergunta de novo,
até 3 vezes. O log registra o motivo de um cancelamento.

A análise também roda sem o menu, no PowerShell. Acrescente `-AbrirDocker` para abrir o Docker se estiver desligado:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\docker-manutencao\Compactar-Docker.ps1" -Simular
```

## Manutenção completa (opção 2)

Salve seu trabalho, ligue o notebook na tomada, escolha a opção `2`, aceite o aviso de administrador, leia o resumo
e digite `SIM`. O fluxo:

1. mostra o diagnóstico e o ganho estimado por disco, e termina ali se nenhum disco recuperar 5 GB ou mais;
2. apaga o cache de build do Docker sem uso e as limpezas opcionais que você aceitar;
3. fecha o Docker e o WSL, compacta os discos, reabre o Docker e religa os containers que estavam ativos;
4. mostra o antes e depois. O log fica em `%USERPROFILE%\docker-manutencao\logs`.

Antes da confirmação final, o fluxo pergunta sobre cada limpeza opcional que encontrar. Sem resposta clara, vale não:

| Limpeza opcional | O que sai | O que fica |
|---|---|---|
| Versões antigas do VS Code Server | Todas menos as 2 mais recentes, no volume `vscode` dos dev containers | Extensões; nada sai se houver dev container ligado |
| Imagens sem container | As listadas na tela | As usadas por algum container, ligado ou parado |

Leia a lista antes de aceitar a limpeza de imagens: as públicas podem ser baixadas de novo, mas as construídas na
máquina teriam de ser refeitas, e as de registro privado dependem de acesso. A opção `1` mostra a mesma lista e o
ganho de cada limpeza, sem alterar nada.

Não interrompa a compactação. Em HD mecânico ela pode demorar bastante.

O fluxo pula, com aviso, distribuições em WSL 1 e discos esparsos, que não podem ser compactados desta forma.
Compactar libera espaço na unidade onde o disco está, que nem sempre é o `C:`.

## Só o diagnóstico

No terminal do Linux (WSL), sem alterar nada. Acrescente `--iniciar-docker` para abrir o Docker se estiver desligado:

```bash
bash "$(wslpath "$(powershell.exe -NoProfile -Command '$env:USERPROFILE' | tr -d '\r')")/docker-manutencao/diagnostico.sh"
```

| Marca | Significado | O que fazer |
|---|---|---|
| `[OK]` | Dentro do desejado | Nada |
| `[INFO]` | Dado para contexto | Nada |
| `[ATENCAO]` | Fora do desejado | Corrigir quando puder |
| `[CRITICO]` | Risco de o Docker parar | Corrigir logo |
| `[PULADO]` | Não foi verificado | Ver o motivo na própria linha e rodar de novo |

As correções estão em [references/plano-de-ajuste.md](references/plano-de-ajuste.md):

| Achado | Etapa |
|---|---|
| Swap desligado ou `swapFile` com variável | 2 e 3 |
| Logs sem limite ou cache de build alto | 2 e 4 (com o driver `local`, os logs já têm limite) |
| Muitas versões do VS Code Server | 5, ou aceite a limpeza na opção `2` do menu |
| "Compactar recupera até X GB" | 6, pelo atalho do fluxo completo |
| Container sem limite de memória | 7 |
| Atalho com scripts diferentes | Rodar `Instalar.cmd` da versão mais nova |
| `C:` com pouco espaço | 5 e 6; se não bastar, liberar arquivos do Windows |

Faça sempre o backup da etapa 2 antes de mudar configurações. O `daemon.json` deve ser mudado pela tela do Docker
(etapa 4): editado por fora, pode voltar ao valor antigo.

### Mudar os limites

Defina a variável antes do comando. Exemplo: `C_ATENCAO_GB=80 bash .../diagnostico.sh`.

| Variável | Padrão | Controla |
|---|---|---|
| `DOCKER_ESPERA_S` | 180 | Segundos de espera para o Docker abrir com `--iniciar-docker` |
| `C_CRITICO_GB` | 20 | Espaço livre no `C:` considerado crítico |
| `C_ATENCAO_GB` | 50 | Espaço livre no `C:` que gera atenção |
| `RECUPERAVEL_GB` | 5 | Ganho mínimo para sugerir compactação |
| `CACHE_MAX_GB` | 10 | Cache de build máximo |
| `VSCODE_MAX` | 2 | Versões do VS Code Server a manter |
| `VOLUME_GRANDE_GB` | 5 | Tamanho a partir do qual um volume é listado |
| `IMAGENS_MEDICAO` | `alpine:3` e outras comuns | Imagens já baixadas que podem medir o uso interno do disco |

No fluxo completo, o ganho mínimo é o parâmetro `-MinimoGB`.

## Com o Claude Code

Com a skill instalada, digite `/ajuste-docker-wsl` (pelo plugin, `/ajuste-docker-wsl:ajuste-docker-wsl`) ou peça "confira as configurações do Docker". O Claude roda o
diagnóstico, explica os achados e pede autorização antes de mudar algo. O fluxo completo continua sendo iniciado
por você, porque desligar o WSL encerra a sessão do Claude.

## Cuidados

- **Não apague volumes em massa.** Evite `docker volume prune`, `docker system prune --volumes` e a opção 4 das
  ferramentas avançadas. Bancos de dados aparecem como "não usados" quando o container não existe.
- **`wsl --shutdown` fecha tudo:** containers, terminais do Linux, VS Code remoto e Claude. Salve antes.
- **Mudanças no `.wslconfig`** só valem depois do `wsl --shutdown`.
- **Limite de log** só vale para containers criados depois da mudança.

## Conteúdo

| Arquivo | Função |
|---|---|
| `Instalar.cmd` | Instala e remove, com dois cliques |
| `scripts/Instalar.ps1`, `scripts/instalar-skill.sh` | Usados pelo `Instalar.cmd` |
| `scripts/Compactar-Docker.ps1` | Menu; `-Simular` (análise, com `-AbrirDocker` opcional), `-Completo` (manutenção completa) e `-Avancado` abrem direto |
| `scripts/diagnostico.sh` | Diagnóstico; não altera configurações nem dados |
| `references/plano-de-ajuste.md` | Etapas de correção, conferência e como desfazer |
| `SKILL.md` | Instruções para o Claude |
| `LICENSE` | Licença MIT |

## Mudanças

**1.0.2**

- Nas ferramentas avançadas, limpar o cache de build e executar o `fstrim` também pedem `SIM`. Reinstale o atalho para
  receber a mudança.

**1.0.1**

- Ícone, exemplos de uso, seção de segurança e resumo em inglês na página do projeto. Os scripts não mudaram.

**29/12/2026**

- Distribuição também como plugin do Claude Code.
- O diagnóstico avisa quando o atalho do Windows usa scripts diferentes dos da skill.
- Abre o Docker Desktop quando ele está desligado: `--iniciar-docker` no diagnóstico, pergunta na opção `1` do menu.
- O diagnóstico confere o limite de cache que está valendo, e não só o que está escrito no `daemon.json`.
- O plano manda mudar o `daemon.json` pela tela do Docker, porque a edição por fora pode ser desfeita.
- O resultado do diagnóstico conta os itens que não foram verificados.
- A análise mostra o ganho com versões antigas do VS Code Server e com imagens sem container, e a manutenção
  completa pergunta se quer apagar cada uma.
- O resumo informa também o que não será alterado.
- O atalho abre um menu para escolher o que fazer primeiro. Reinstale para trocar o atalho antigo.
- A confirmação aceita `sim` em minúsculas, repete a pergunta em caso de engano e registra o motivo do cancelamento.
- As ferramentas avançadas conferem o administrador e pedem confirmação antes de desligar o WSL.
- Instalação pelo Windows com `Instalar.cmd`, sem depender do Claude; a skill virou opcional.
- Funciona com qualquer distribuição WSL 2, com várias ou com nenhuma, e em perfis do Windows com acento.
- Fluxo completo com uma única confirmação e prévia sem alterações.

**27/12/2026**

- Encontra o disco do Docker em qualquer unidade e avisa quando ele está fora do `C:`.
- Não pede limite de log quando o Docker usa o driver `local`, que já limita sozinho.
- Resume os containers parados em uma linha e detalha só os que estão rodando.
- Mede o uso interno com outra imagem já baixada se não houver a `alpine:3`.
