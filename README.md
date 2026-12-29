# Ajuste do Docker e do WSL

Plugin do Claude Code, e também pacote independente para Windows, que mede disco, memória e configurações do Docker
Desktop com WSL 2, aponta riscos e compacta os discos virtuais, que crescem com o uso e não encolhem sozinhos.

> **English:** Claude Code plugin, also usable as a standalone Windows package, that checks disk, memory, swap, logs, build
> cache and volumes of Docker Desktop with WSL 2, explains the findings and helps fix them. It can also compact the WSL
> virtual disks (`.vhdx`), which grow with use and never shrink on their own. Messages and docs are in Brazilian Portuguese.
> Nothing is deleted without your confirmation, except items you run directly in the advanced tools menu.

Requisitos: Windows 10 ou 11 e Docker Desktop com WSL 2. O plugin roda no Claude Code instalado dentro do WSL.

## Com o Claude Code

```
/plugin marketplace add vmaicon/ajuste-docker-wsl
/plugin install ajuste-docker-wsl@docker-wsl
```

Depois, peça "confira as configurações do Docker" ou digite `/ajuste-docker-wsl:ajuste-docker-wsl`. O Claude abre o
Docker se estiver desligado, explica os achados e pede autorização antes de mudar configurações ou apagar dados.

Se você já tinha a skill em `~/.claude/skills/ajuste-docker-wsl`, retire-a dessa pasta para não ficar com duas.

**Atualizar**, no terminal:

```bash
claude plugin marketplace update docker-wsl
claude plugin update ajuste-docker-wsl@docker-wsl
```

O atalho **Manutencao do Docker** usa uma cópia própria, que o plugin não atualiza sozinho. O diagnóstico avisa quando
ela é diferente, e o Claude oferece a reinstalação.

### Exemplos de pedidos

- **"Confira as configurações do Docker."** Roda o diagnóstico e apresenta os achados do mais grave ao menos grave, com
  os números medidos na hora.
- **"Meu C: está quase cheio. O Docker é o culpado?"** Mostra o tamanho dos discos virtuais, em que unidade eles estão e
  quanto a compactação devolveria.
- **"O Docker trava quando subo vários projetos."** Confere memória, swap e containers sem limite, e propõe só os ajustes
  que os números justificam.
- **"Quero limitar o cache de build a 10 GB."** Indica a mudança na tela do Docker Desktop e depois confere o valor que
  está valendo.

## Segurança: o que é alterado e quando

| Ação | Quem inicia | Confirmação |
|---|---|---|
| Diagnóstico e análise | Claude ou você | Não altera configurações nem apaga dados. Cria e remove um container temporário |
| Abrir o Docker Desktop | Claude, pela skill, ou você | A opção `1` do menu pergunta; as opções `2` e `3` abrem direto |
| Mudar o `.wslconfig` ou os limites de memória de um projeto | Claude | Só com a sua autorização |
| Limpar só o cache de build (opção `3`) | Só você, pelo atalho | `SIM` |
| Manutenção completa (opção `2`): limpar o cache, desligar o WSL e compactar os discos | Só você, pelo atalho | Administrador do Windows, resumo do que será feito e `SIM` |
| Apagar imagens sem container ou versões antigas do VS Code Server | Só você, pelo atalho | Uma pergunta para cada uma; sem resposta clara, vale não |
| Ferramentas avançadas do menu | Só você | Variam. A limpeza de cache e o `fstrim` rodam direto; as demais ações que alteram algo pedem confirmação |

- **Administrador:** só para a compactação, feita com o `diskpart` do Windows, e para as ferramentas avançadas.
- **Container privilegiado:** a compactação usa um, temporário, para rodar o `fstrim` no disco do Docker.
- **Volumes e bancos de dados:** a manutenção completa não apaga volumes. A única opção que faz isso é a 4 das ferramentas
  avançadas, em vermelho e com confirmação própria. A skill proíbe o Claude de usá-la.
- **Rede:** os scripts não enviam dados a nenhum serviço. A manutenção pode baixar a imagem pública `alpine:3`.
- **Dados:** os logs ficam em `%USERPROFILE%\docker-manutencao\logs` e contêm nomes de containers, imagens e pastas. Pelo
  Claude Code, o resultado do diagnóstico entra na conversa, como qualquer comando que ele roda.

## Sem o Claude Code

Baixe o zip da versão, extraia tudo e dê dois cliques em `Instalar.cmd`. O uso está no
[README do pacote](skills/ajuste-docker-wsl/README.md).

## Publicar uma versão

1. Aumente `version` em `.claude-plugin/plugin.json`. Sem isso, quem já instalou não recebe a mudança.
2. Anote a mudança em "Mudanças", no README do pacote.
3. Confira com `claude plugin validate .` e faça o commit.
4. Crie a tag e o zip para quem não usa o Claude, trocando o número da versão:

   ```bash
   git tag v1.0.1
   git archive --format=zip --prefix=ajuste-docker-wsl/ -o ajuste-docker-wsl_1.0.1.zip v1.0.1:skills/ajuste-docker-wsl
   ```

5. Envie o commit e a tag, e anexe o zip à versão publicada.

## Licença

[MIT](LICENSE).
