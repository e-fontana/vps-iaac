# Imagem do servidor T3 Code (https://github.com/pingdotgg/t3code) para a VPS (linux/arm64):
# Node + `t3` + Claude Code + Codex + OpenCode + Command Code + git + gh. Roda como UID 1000 (usuário "node" da imagem base).
# Publicada por .github/workflows/t3code-image.yml em ghcr.io/e-fontana/t3code:<versão do t3>-<revisão>.
#
# Atualizar: mude os ARGs (versões) e a tag no workflow; se mudar só este arquivo, some 1 à revisão.
# O pacote npm `t3` é um lançador: na PRIMEIRA execução baixa o executável da mesma versão do GitHub
# Releases (confere o SHA-256) para $T3CODE_HOME/runtime, que fica no volume. Precisa sair para github.com.
# Documentação: docs/aplicacoes/t3code.md
FROM node:22.24.0-bookworm-slim

ARG T3_VERSION=0.1.17
ARG CLAUDE_CODE_VERSION=2.1.354
ARG CODEX_VERSION=0.179.0
ARG OPENCODE_VERSION=1.19.6
ARG COMMAND_CODE_VERSION=1.100.1

# Ferramentas que os agentes usam o tempo todo. `gh` vem do repositório oficial do GitHub CLI.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git openssh-client ripgrep \
 && mkdir -p -m 755 /etc/apt/keyrings \
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends gh \
 && rm -rf /var/lib/apt/lists/*

RUN npm install -g "t3@${T3_VERSION}" "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" "@openai/codex@${CODEX_VERSION}" \
    "opencode-ai@${OPENCODE_VERSION}" "command-code@${COMMAND_CODE_VERSION}" \
 && npm cache clean --force

# Tudo que muda vive no volume montado em /data (HOME dos agentes, estado do T3 Code e projetos).
ENV HOME=/data/home \
    T3CODE_HOME=/data/t3 \
    T3CODE_HOST=0.0.0.0 \
    T3CODE_PORT=3773 \
    T3CODE_TELEMETRY_ENABLED=false \
    DO_NOT_TRACK=1 \
    T3CODE_SERVER_BROWSER_SANDBOX=0
WORKDIR /data/projects
USER 1000:1000
EXPOSE 3773
CMD ["t3", "serve", "--host", "0.0.0.0", "--port", "3773", "--base-dir", "/data/t3"]
