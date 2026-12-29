# Ajuste do Docker e do WSL

Plugin do Claude Code, e também pacote independente para Windows, que mede disco, memória e configurações do Docker
Desktop com WSL 2, aponta riscos e compacta os discos virtuais, que crescem com o uso e não encolhem sozinhos.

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

## Sem o Claude Code

Baixe o zip da versão, extraia tudo e dê dois cliques em `Instalar.cmd`. O uso está no
[README do pacote](skills/ajuste-docker-wsl/README.md).

## Publicar uma versão

1. Aumente `version` em `.claude-plugin/plugin.json`. Sem isso, quem já instalou não recebe a mudança.
2. Anote a mudança em "Mudanças", no README do pacote.
3. Confira com `claude plugin validate .` e faça o commit.
4. Crie a tag e o zip para quem não usa o Claude, trocando o número da versão:

   ```bash
   git tag v1.0.0
   git archive --format=zip --prefix=ajuste-docker-wsl/ -o ajuste-docker-wsl_1.0.0.zip v1.0.0:skills/ajuste-docker-wsl
   ```

5. Envie o commit e a tag, e anexe o zip à versão publicada.

## Licença

[MIT](LICENSE).
