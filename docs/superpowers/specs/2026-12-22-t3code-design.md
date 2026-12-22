# T3 Code na VPS (substitui o OpenBot) — desenho

Data: 2026-12-22. Estado: **aguardando aprovação** (nada foi construído).

## Intenção
Disparar agentes de código (Claude Code, Codex) pelo navegador, rodando na VPS, com os computadores do usuário desligados.
O [T3 Code](https://github.com/pingdotgg/t3code) (MIT, servidor headless `t3 serve`) entra no lugar do OpenBot.
Junto, a VPS fica mais leve: o OpenBot e o `sanar-proxy` saem (≈ 2 GB de RAM liberados; medido em 2026-12-22).

## Metas
- T3 Code acessível por `https://t3.eduardofontana.dev`, **só pela VPN** (mesmo padrão do ArgoCD: Traefik + cert-manager).
- Versões fixas (nada de `latest`), imagem `linux/arm64` própria, construída no CI e publicada no GHCR.
- Dados persistentes (repositórios, logins dos agentes) num volume.
- Remover por completo o OpenBot e o `sanar-proxy`: manifests, Application, scripts em `templates/openbot/`, docs e menções.

## Não metas
- Não expor porta pública. Não usar imagem de terceiros. Não rodar fora do k3s/GitOps.
- Não enxugar a observabilidade, o SeaweedFS ou o ArgoCD agora (ficam como próximo passo, com medição).

## Abordagem escolhida (A) e por que
Imagem própria (Dockerfile no repositório com Node, `t3`, Claude Code, Codex, git, `gh`), Deployment de 1 réplica (`Recreate`), volume `local-path`.
Descartadas: imagem de terceiros (sem verificação, instala ferramentas na 1ª execução, sem versão fixa) e host com systemd (foge do GitOps, sem isolamento nem limite de memória).

## Decisões (do usuário)
- Usar a abordagem A.
- Apagar os dados do OpenBot (volume `openbot-data`, 20Gi), junto com o Secret `sanar-proxy` (e `openbot-env`, se existir) — com confirmação no momento de apagar.
- O T3 Code pode ter limite de memória maior: **request 1Gi, limit 6Gi** (proposta do assistente, aceita).

## Chamadas do assistente (corrija se discordar)
- Agentes: Claude Code e Codex.
- Segurança: NetworkPolicy no molde da do OpenBot (sem ingress do cluster exceto o Traefik; egress só DNS e internet; bloqueia 10/8, 172.16/12, 192.168/16, 100.64/10, 169.254/16); sem token de ServiceAccount; UID não-root.
- Namespace `t3code`; Application automática em `gitops/groups/workloads/t3code.yaml`, manifests em `gitops/manifests/t3code/`.
- Logins dos agentes feitos uma vez com `kubectl exec` (o assistente não vê nem grava credenciais); chaves de API, se houver, em Secret criado pelo usuário.
- O perfil seccomp customizado e o `seccomp-installer` **não** são necessários (eram do Electron do OpenBot): remover.
- Ordem segura: (1) T3 Code no ar e validado; (2) só então remover OpenBot/sanar-proxy; (3) apagar volume e Secrets com a confirmação do usuário.

## Verificado em 2026-12-22 (Task 1, somente leitura)
Fontes: [README](https://github.com/pingdotgg/t3code/blob/main/README.md), [remote-access](https://github.com/pingdotgg/t3code/blob/main/docs/user/remote-access.md), [install](https://github.com/pingdotgg/t3code/blob/main/docs/user/install.md), [CLI](https://github.com/pingdotgg/t3code/blob/main/docs/user/cli.md), [background-service](https://github.com/pingdotgg/t3code/blob/main/docs/user/background-service.md) e o pacote npm `t3@0.1.17` (lido, não executado).
- **Versões a fixar:** `t3` 0.1.17, `@anthropic-ai/claude-code` 2.1.354, `@openai/codex` 0.179.0 (`npm view`).
- **`arm64`:** o lançador lista `linux-arm64` como suportado e o release v0.1.17 publica `t3-0.1.17-linux-arm64.tar.gz` com checksum em `SHA256SUMS`.
- **Como o `t3` funciona:** o pacote npm é só um lançador; na primeira execução baixa o executável da mesma versão do GitHub Releases, confere o SHA-256 e guarda em `$T3CODE_HOME/runtime` (padrão `~/.t3`). Precisa de saída para `github.com` na primeira vez.
- **Servidor:** `t3 serve --host 0.0.0.0 --port 3773 --base-dir <dir>` (flags e variáveis `T3CODE_HOST`, `T3CODE_PORT`, `T3CODE_HOME`); porta padrão **3773**. `t3 pair` (dentro do pod) gera o link de pareamento, que **vale como senha**; sessões sem uso por 30 dias exigem novo pareamento.
- **HTTPS:** o app hospedado `app.t3.codes` exige um endpoint HTTPS; o nosso (Traefik + Let's Encrypt) atende. Os apps desktop e de celular também conectam.
- **Telemetria:** desligável com `T3CODE_TELEMETRY_ENABLED=false` e `DO_NOT_TRACK=1` (vamos desligar).
- **Navegador do servidor:** baixa ~120 MB de Chromium no primeiro uso, não roda como root e o sandbox do Chrome pode falhar em contêiner; a doc oferece `T3CODE_SERVER_BROWSER_SANDBOX=0`.

## Atualização (2026-12-22, depois de rodar no cluster)
- Verificado: build `arm64`, pod, certificado, acesso pela VPN, NetworkPolicy, persistência de sessões e logins no volume, T3 Connect (desktop e celular), navegador direto pelo domínio, ~566 MiB ocioso.
- O app desktop pela rota direta do domínio **falhava** com `401` no `/ws` (`url_mismatch`): o Traefik envia `X-Forwarded-Proto: wss` em WebSockets e o T3 Code só aceita `https`. Correção preparada: Middleware `forwarded-proto-https` + provedor `kubernetesCRD` ligado no Traefik (testada só localmente).
- Decisão posterior do usuário: usar também o T3 Connect para o app desktop e o celular.
- Acrescentados à imagem a pedido do usuário: OpenCode e Command Code.
- Ainda não verificado: o Middleware no cluster, o build `arm64` da imagem `0.1.17-2`, o navegador embutido, o consumo com agentes rodando.

## Como saber que deu certo
- `https://t3.eduardofontana.dev` abre pela VPN e não responde fora dela.
- Uma thread com Claude Code e outra com Codex rodam na VPS e continuam com o notebook desligado.
- O pod do T3 Code não alcança Postgres, Redis, ArgoCD nem o metadata da Oracle.
- Memória livre do nó ≥ 3 GB com o T3 Code ocioso.
