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
# A série 2 do OpenCode sai no pacote @opencode/cli (o antigo "opencode-ai" parou na 1.19.6).
ARG OPENCODE_VERSION=2.6.6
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

# Os CLIs são instalados num prefixo próprio (/opt/npm-seed), e não em /usr/local: o entrypoint copia essa árvore inteira
# (inclusive o node_modules/.package-lock.json, que o npm usa para reconhecê-la) para o volume na primeira subida.
RUN npm install -g --prefix /opt/npm-seed "t3@${T3_VERSION}" "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" "@openai/codex@${CODEX_VERSION}" \
    "@opencode/cli@${OPENCODE_VERSION}" "command-code@${COMMAND_CODE_VERSION}" \
 && npm cache clean --force

# Ponto de entrada: copia os CLIs para o volume (veja entrypoint.sh) e só então inicia o servidor. O seed-id muda quando
# uma versão fixada acima muda; é o que faz uma imagem nova refazer a cópia.
COPY entrypoint.sh /usr/local/bin/t3code-entrypoint
RUN chmod 755 /usr/local/bin/t3code-entrypoint \
 && echo "t3=${T3_VERSION} claude=${CLAUDE_CODE_VERSION} codex=${CODEX_VERSION} opencode=${OPENCODE_VERSION} commandcode=${COMMAND_CODE_VERSION}" > /usr/local/share/t3code-seed-id

# Tudo que muda vive no volume montado em /data (HOME dos agentes, estado do T3 Code e projetos).
# NPM_CONFIG_PREFIX/PATH: os pacotes globais da imagem ficam em /usr/local (do root, imutável). Quem atualizar um CLI
# pelo T3 Code ou por `npm install -g` instala a versão nova em /data/npm-global (volume) e ela passa na frente no PATH.
# O entrypoint copia os CLIs da imagem para lá na primeira subida (e quando uma imagem nova muda as versões).
# Para voltar às versões da imagem: apague /data/npm-global/.image-seed e reinicie o pod. Veja docs/aplicacoes/t3code.md.
ENV NPM_CONFIG_PREFIX=/data/npm-global \
    PATH=/data/npm-global/bin:$PATH \
    HOME=/data/home \
    T3CODE_HOME=/data/t3 \
    T3CODE_HOST=0.0.0.0 \
    T3CODE_PORT=3773 \
    T3CODE_TELEMETRY_ENABLED=false \
    DO_NOT_TRACK=1 \
    T3CODE_SERVER_BROWSER_SANDBOX=0
WORKDIR /data/projects
USER 1000:1000
EXPOSE 3773
ENTRYPOINT ["/usr/local/bin/t3code-entrypoint"]
CMD ["t3", "serve", "--host", "0.0.0.0", "--port", "3773", "--base-dir", "/data/t3"]
