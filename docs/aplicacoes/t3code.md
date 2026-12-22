# T3 Code

> **Resumo:** o [T3 Code](https://github.com/pingdotgg/t3code) é uma interface web para dirigir agentes de código (Claude Code e Codex). Aqui ele roda na VPS, gerenciado pelo ArgoCD, em `https://t3.eduardofontana.dev` (só pela VPN). Os agentes continuam trabalhando com os seus computadores desligados.
> **Para quem:** quem vai instalar, atualizar ou diagnosticar o T3 Code. **Dificuldade:** intermediária.
> **Palavras-chave:** t3code, t3 code, t3 serve, agentes, claude code, codex, pareamento, t3 pair, ghcr-pull, websocket, ImagePullBackOff, OOMKilled, networkpolicy.

## O que é e onde fica
- Namespace `t3code`. Um Deployment com **1 réplica** (estratégia `Recreate`) da imagem própria `ghcr.io/e-fontana/t3code`, para `arm64`, com versão fixa.
- Endereço `https://t3.eduardofontana.dev`, **só pela VPN**: o Traefik cuida do HTTPS e o cert-manager emite o certificado (Secret `t3code-tls`).
- Dados em `/data`, num volume `local-path` (disco da VPS, **sem backup automático**): o `HOME` dos agentes (logins do Claude Code e do Codex), o estado do T3 Code (`/data/t3`) e os projetos (`/data/projects`).
- Memória: **request 1Gi, limit 6Gi**. Se o pod passar do limite, o kernel mata só ele (`OOMKilled`) e o resto do cluster segue de pé.
- Código: `gitops/groups/workloads/t3code.yaml` (Application **automática**), `gitops/manifests/t3code/` e `images/t3code/Dockerfile`.
- Licença do T3 Code: MIT (o nome e a marca não entram na licença; veja o README do projeto).

### As peças
| Arquivo | O que faz |
|---|---|
| `images/t3code/Dockerfile` | A imagem: Node, `t3`, Claude Code, Codex, OpenCode, Command Code, git, `gh`, `ripgrep`. Versões fixas nos `ARG`s |
| `.github/workflows/t3code-image.yml` | Constrói a imagem (`linux/arm64`) e publica no GHCR quando o Dockerfile muda na `main` |
| `gitops/manifests/t3code/namespace.yaml` | Cria a namespace `t3code` |
| `gitops/manifests/t3code/t3code.yaml` | O volume `t3code-data`, o Deployment e o Service |
| `gitops/manifests/t3code/ingress.yaml` | O endereço e o certificado |
| `gitops/manifests/t3code/middleware.yaml` | Middleware do Traefik que força `X-Forwarded-Proto: https`; sem ele o app desktop não conecta pelo domínio (veja *Se der errado*) |
| `gitops/manifests/t3code/networkpolicy.yaml` | Isola o pod do resto da VPS |

### Segurança
Os agentes rodam com **acesso total dentro do contêiner, sem pedir confirmação** (comandos, arquivos, rede, navegador). Por isso:
- O pod não recebe o token da ServiceAccount nem as variáveis dos Services do cluster.
- A NetworkPolicy só deixa entrar o Traefik e só deixa sair DNS e a internet: bloqueia os pods e Services do cluster (Postgres, Redis, S3, API, Grafana, ArgoCD), a rede da Oracle (`10.0.0.0/16`), a VPN (`100.64.0.0/10`) e o metadata da instância (`169.254.169.254`). **Limite:** o IP público da VPS continua alcançável; hoje os serviços estão atrás da VPN, mas uma porta aberta na internet no Terraform também ficaria visível para os agentes.
- Todos os agentes compartilham o mesmo usuário (UID 1000): um agente consegue ler os arquivos e os logins dos outros.
- O sandbox do Chromium do navegador embutido está **desligado** (`T3CODE_SERVER_BROWSER_SANDBOX=0`), porque o contêiner não tem o perfil de seccomp que ele exigiria. O isolamento fica por conta do contêiner e da NetworkPolicy.
- **O servidor imprime um token de pareamento nos logs ao iniciar.** Os logs do cluster vão para o Loki, então trate os logs de inicialização do `t3code` como se contivessem uma senha: não os cole em lugar nenhum e use sempre `t3 pair` (abaixo) para parear. O token de uso único vale cerca de 5 minutos (a saída do `t3 pair` mostra a linha `Expires`).
- A telemetria do T3 Code está desligada (`T3CODE_TELEMETRY_ENABLED=false`, `DO_NOT_TRACK=1`).

## Instalar
1. **Imagem.** O push na `main` com o `images/t3code/` dispara o workflow `t3code-image`. Espere ele terminar e confira o pacote `t3code` em `github.com/e-fontana?tab=packages` (nasce **privado**).
2. **Secret de pull (antes do push do manifest).** Para o cluster baixar a imagem privada (veja [Imagem privada e tokens](imagem-privada-e-tokens.md)):
   ```bash
   KUBECTL="ssh ubuntu@100.95.76.83 sudo k3s kubectl" bash templates/api/create-pull-secret.sh t3code ghcr-pull
   ```
   Se a namespace ainda não existir, rode depois do primeiro Sync; o pod tenta de novo sozinho.
3. **DNS.** Na Cloudflare, registro `A` `t3` → `100.95.76.83`, com o **proxy desligado** ([Expor com domínio](expor-com-dominio.md)).
4. **Commit e push** dos manifests. A Application `t3code` é automática.
5. **Login dos agentes, uma vez** (a sessão fica no volume e sobrevive a reinícios e Syncs):
   ```bash
   ssh -t ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code exec -it deploy/t3code -- claude auth login'
   ssh -t ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code exec -it deploy/t3code -- codex login'
   ```
   **Outros CLIs instalados na imagem:** `opencode` (OpenCode, série 2, pacote npm `@opencode/cli`; o pacote antigo `opencode-ai` parou na 1.19.6; o T3 Code o reconhece como agente: `opencode auth login`) e `cmd` (Command Code, também `commandcode`). Faça o login de cada um com `kubectl exec -it deploy/t3code -- <comando>`, como nos agentes acima; o login do Command Code é `cmd login` (confirmado pela ajuda do `cmd`); o botão **Sign in** do T3 Code **não funciona** com ele (veja *Se der errado*). Os logins ficam em `/data/home`, no volume.
6. **Parear** o navegador ou o app com o servidor (o link vale como senha):
   ```bash
   ssh -t ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code exec -it deploy/t3code -- t3 pair'
   ```
   Abra o link de pareamento, ou use o endereço `https://t3.eduardofontana.dev` no app web (`app.t3.codes`), no desktop ou no celular. Sessões sem uso por 30 dias precisam parear de novo. Para listar ou revogar sessões: `t3 auth --help` dentro do pod.

## Conectar o app desktop e o celular
- **Navegador:** abra `https://t3.eduardofontana.dev` com a VPN ligada e pareie com `t3 pair` (passo 6 de *Instalar*). Funciona direto.
- **App desktop, direto pelo domínio:** adicione a rota `https://t3.eduardofontana.dev` em **Settings → Environments → Add route**. Depende do Middleware `forwarded-proto-https` (veja *Se der errado*): sem ele o app recebe `401` no WebSocket.
- **T3 Connect (relay do T3 Code, funciona sem a VPN):** no pod, `t3 connect`; como o pod não tem navegador, aperte `H` (modo headless), abra o endereço `accounts.t3.codes/device` que ele mostra e confirme o código com a sua conta T3. Depois **reinicie o pod** (`kubectl -n t3code rollout restart deploy/t3code`) para o servidor montar o túnel, e confira com `t3 connect status` (`Environment link: provisioned`, túnel conectado). No app, entre com a mesma conta T3. O erro `Service setup failed … systemd` do `t3 connect` é esperado no contêiner e pode ser ignorado. Conectar por esse caminho passa pelos servidores do T3 Connect (T3 Tools, Inc.). Contas gratuitas ligam até 3 máquinas.
- Fixe o nome do environment (o padrão é o nome do pod, que muda a cada reinício): `t3 environment name "VPS"` dentro do pod.

## Atualizar
Há dois caminhos, e eles convivem:

**1. Pelo Git (versões fixas e reproduzíveis).** Muda a versão e publica uma imagem nova:
1. No `images/t3code/Dockerfile`, mude os `ARG`s (`T3_VERSION`, `CLAUDE_CODE_VERSION`, `CODEX_VERSION`, `OPENCODE_VERSION`, `COMMAND_CODE_VERSION`).
2. Em `.github/workflows/t3code-image.yml`, mude `TAG` (`<versão do t3>-<revisão>`; se só mudou o Dockerfile, some 1 à revisão).
3. Em `gitops/manifests/t3code/t3code.yaml`, mude a tag da `image`.
4. Push: o workflow publica a imagem e o ArgoCD troca o pod. Os dados em `/data` ficam.

**2. Pelo próprio app (a partir da imagem 0.1.17-3).** Os CLIs da imagem ficam em `/usr/local`, que é do `root` e imutável; antes, o botão de atualizar falhava com `EACCES … /usr/local/lib/node_modules`. Agora `NPM_CONFIG_PREFIX=/data/npm-global` e o `PATH` apontam para o volume: o botão de atualizar do T3 Code (ou `claude update`, `npm install -g …`) instala a versão nova em `/data/npm-global`, e ela passa na frente da versão da imagem. Ela sobrevive a reinícios do pod.
- **Fora do Git:** as versões atualizadas desse jeito não aparecem no repositório. A cópia do volume sempre ganha: depois da primeira atualização de um CLI, subir a versão dele pelo Git (caminho 1) **não tem efeito** enquanto existir a cópia do volume.
- **Voltar às versões da imagem** (por exemplo depois de uma atualização que quebrou): `kubectl -n t3code exec deploy/t3code -- rm -rf /data/npm-global`.
- Os agentes rodam com acesso total no pod e conseguem trocar esses binários; no caminho 1 eles são do `root`.
- Esta é uma exceção consciente à regra do projeto de versões fixas, escolhida pelo usuário em 22/12/2026 para poder atualizar os CLIs sem um PR.
- Testado só num contêiner `amd64` local: `npm install -g` de uma versão antiga passa na frente da imagem, `claude update` atualiza dentro do volume (2.1.350 → 2.1.355) e a imagem fica intacta. **Não testado** o botão do T3 Code no cluster.

### Publicar uma mudança de imagem e de manifest ao mesmo tempo
O Deployment usa a estratégia `Recreate` (o volume só admite um pod): o pod antigo é parado **antes** de o novo baixar a imagem. Se um merge muda a tag da imagem, e a imagem ainda não existe porque o workflow acabou de começar, o T3 Code fica fora do ar até o CI terminar (cerca de 4 minutos) e o pod novo conseguir baixar (`ImagePullBackOff` enquanto isso). Para evitar, publique primeiro só o `images/t3code/` e o workflow, espere o CI e só então a tag nova no manifest. Se um merge também mexe no Traefik (por exemplo, o provedor `kubernetesCRD`), ele reinicia por alguns segundos, e o ArgoCD, o Grafana e a API ficam fora do ar nesse intervalo.

## Operação
```bash
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code get pods,pvc,ingress,certificate'
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code rollout restart deploy/t3code'   # reinicia (os dados ficam)
```

## Como saber que deu certo
- `kubectl -n t3code get pods` mostra o pod `Running` e `1/1` (a primeira subida leva um ou dois minutos: o `t3` baixa o seu executável do GitHub), o PVC `Bound` e o `certificate` `READY=True`.
- `https://t3.eduardofontana.dev` abre com a VPN ligada e **não** abre fora dela.
- Uma conversa com o Claude Code e outra com o Codex rodam e continuam depois de `rollout restart` (logins e projetos permanecem).

**Verificado no cluster (22/12/2026, `arm64`):** o build da imagem no CI e o pod `Running 1/1`; certificado e `https://t3.eduardofontana.dev` com `200` pela VPN; o pod alcança o GitHub e **não** alcança Postgres, ArgoCD nem o metadata da Oracle; ~566 MiB de memória com o servidor ocioso; sessões de pareamento, logins dos agentes e nome do environment sobrevivem a reinício do pod; o navegador conecta direto pelo domínio; **o app desktop conecta direto pelo domínio depois do Middleware `forwarded-proto-https`** (sessão com `last connected` pelo Traefik, e confirmação do usuário); a imagem `0.1.17-2` roda em `aarch64` com OpenCode, Command Code, Claude Code, Codex e `gh` nas versões fixadas; o T3 Connect liga (túnel conectado) e o app desktop e o iPhone conectaram por ele (depois, o usuário o desligou de propósito; a credencial da conta fica guardada e `t3 connect link` o liga de novo).
**Não verificado:** se o provedor do Command Code passa a funcionar no T3 Code depois do `cmd login`; se o vínculo do T3 Connect sobrevive a um reinício (não testado: ele está desligado de propósito); o navegador embutido do T3 Code; o consumo de memória com agentes rodando.

## Descobrir por que uma conexão foi recusada
O servidor devolve `401` no `/ws` sem dizer o motivo ao app, mas **grava o motivo no trace dele**, no volume. Procure o código da falha de DPoP:
```bash
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code exec deploy/t3code -- sh -c "grep -a -h environment.dpop.failure_code /data/t3/userdata/logs/server.trace.ndjson*"'
```
Os códigos: `url_mismatch` (o servidor montou uma URL diferente da que o app assinou: confira `X-Forwarded-Proto` e `Host` no proxy), `time_window` (relógios fora de hora), `key_mismatch`, `access_token_hash_mismatch`, `invalid_proof`, `replay`. Para ver as sessões e se cada uma chegou a conectar: `t3 auth session list` dentro do pod (`last connected: never` = nunca abriu o WebSocket). **Cuidado:** os arquivos de trace guardam a URL completa das requisições, inclusive tickets de WebSocket de vida curta; não cole o conteúdo bruto em lugar nenhum. O código do servidor que decide isso é aberto: `apps/server/src/requestUrl.ts` e `apps/server/src/auth/` no repositório do T3 Code.

## Se der errado
| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Pod em `ImagePullBackOff` / `unauthorized` | Falta o Secret `ghcr-pull` na namespace `t3code`, ou o token expirou | Rode o `create-pull-secret.sh` de novo ([Imagem privada e tokens](imagem-privada-e-tokens.md)) |
| `exec format error` | Imagem `amd64` | A imagem precisa ser `linux/arm64`; refaça o workflow |
| Pod `Running` mas não passa de `0/1` por minutos | Primeira subida baixando o executável, ou sem saída para `github.com` | `kubectl -n t3code logs deploy/t3code` (cuidado com o token de pareamento no log); confira a NetworkPolicy |
| Pod `OOMKilled` | Passou do limit de 6Gi (muitos agentes em paralelo) | Suba o limit em `t3code.yaml` ou reduza os agentes simultâneos |
| Endereço não abre | VPN desligada, registro `A` ausente ou com proxy ligado, ou certificado pendente | [Expor com domínio](expor-com-dominio.md), [Domínio e certificados](../rede-e-certificados/dominio-e-certificados.md) |
| Abre, mas a interface não conecta | WebSocket barrado, ou a NetworkPolicy bloqueando o Traefik | Veja os logs do Traefik e confira o `ingress` da NetworkPolicy |
| App desktop diz `could not establish a WebSocket connection` (rota *Direct*) e o navegador funciona | O Traefik envia `X-Forwarded-Proto: wss` nas requisições de WebSocket; o T3 Code só reconhece `https`, monta a URL como `http://…` e recusa o `/ws` com `401` (`url_mismatch` no trace) | O Middleware `forwarded-proto-https` (`gitops/manifests/t3code/middleware.yaml`) força `https`; confira que ele existe (`kubectl -n t3code get middleware`) e que o Traefik tem o provedor `kubernetesCRD` ligado |
| Atualizar um CLI pelo app falha com `EACCES … /usr/local/lib/node_modules` | Imagem anterior à `0.1.17-3`: os CLIs ficam em `/usr/local`, que é do `root` | Use a imagem `0.1.17-3` ou mais nova (o prefixo do npm passa a ser o volume) ou atualize pelo Git |
| Command Code: **Sign in** no T3 Code falha com `too many arguments for 'acp'. Expected 0 arguments but got 1` | O T3 Code anexa um argumento ao comando `cmd acp`, que não aceita argumentos | Entre no pod e rode `cmd login` (`kubectl -n t3code exec -it deploy/t3code -- cmd login`), confira com `cmd status` e atualize o provedor em **Settings → Providers**. A credencial fica em `/data/home`. Incompatibilidade entre o T3 Code e o Command Code, ainda sem correção |
| Agente pede login de novo | Volume novo ou apagado | Refaça o login dos agentes (passo 5) |

## Veja também
- [Imagem privada e tokens](imagem-privada-e-tokens.md)
- [Expor com domínio](expor-com-dominio.md)
- [Solução de problemas](../suporte/solucao-de-problemas.md)
- [Como o GitOps funciona](../gitops/como-funciona.md)
- Documentação do projeto: [remote access](https://github.com/pingdotgg/t3code/blob/main/docs/user/remote-access.md) e [CLI](https://github.com/pingdotgg/t3code/blob/main/docs/user/cli.md)
