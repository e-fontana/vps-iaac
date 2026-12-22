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
| `images/t3code/Dockerfile` | A imagem: Node, `t3`, Claude Code, Codex, git, `gh`, `ripgrep`. Versões fixas nos `ARG`s |
| `.github/workflows/t3code-image.yml` | Constrói a imagem (`linux/arm64`) e publica no GHCR quando o Dockerfile muda na `main` |
| `gitops/manifests/t3code/namespace.yaml` | Cria a namespace `t3code` |
| `gitops/manifests/t3code/t3code.yaml` | O volume `t3code-data`, o Deployment e o Service |
| `gitops/manifests/t3code/ingress.yaml` | O endereço e o certificado |
| `gitops/manifests/t3code/networkpolicy.yaml` | Isola o pod do resto da VPS |

### Segurança
Os agentes rodam com **acesso total dentro do contêiner, sem pedir confirmação** (comandos, arquivos, rede, navegador). Por isso:
- O pod não recebe o token da ServiceAccount nem as variáveis dos Services do cluster.
- A NetworkPolicy só deixa entrar o Traefik e só deixa sair DNS e a internet: bloqueia os pods e Services do cluster (Postgres, Redis, S3, API, Grafana, ArgoCD), a rede da Oracle (`10.0.0.0/16`), a VPN (`100.64.0.0/10`) e o metadata da instância (`169.254.169.254`). **Limite:** o IP público da VPS continua alcançável; hoje os serviços estão atrás da VPN, mas uma porta aberta na internet no Terraform também ficaria visível para os agentes.
- Todos os agentes compartilham o mesmo usuário (UID 1000): um agente consegue ler os arquivos e os logins dos outros.
- O sandbox do Chromium do navegador embutido está **desligado** (`T3CODE_SERVER_BROWSER_SANDBOX=0`), porque o contêiner não tem o perfil de seccomp que ele exigiria. O isolamento fica por conta do contêiner e da NetworkPolicy.
- **O servidor imprime um token de pareamento nos logs ao iniciar.** Os logs do cluster vão para o Loki, então trate os logs de inicialização do `t3code` como se contivessem uma senha: não os cole em lugar nenhum e use sempre `t3 pair` (abaixo) para parear. O tempo de validade desse token **não foi verificado**.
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
6. **Parear** o navegador ou o app com o servidor (o link vale como senha):
   ```bash
   ssh -t ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code exec -it deploy/t3code -- t3 pair'
   ```
   Abra o link de pareamento, ou use o endereço `https://t3.eduardofontana.dev` no app web (`app.t3.codes`), no desktop ou no celular. Sessões sem uso por 30 dias precisam parear de novo. Para listar ou revogar sessões: `t3 auth --help` dentro do pod.

## Atualizar
1. No `images/t3code/Dockerfile`, mude os `ARG`s (`T3_VERSION`, `CLAUDE_CODE_VERSION`, `CODEX_VERSION`).
2. Em `.github/workflows/t3code-image.yml`, mude `TAG` (`<versão do t3>-<revisão>`; se só mudou o Dockerfile, some 1 à revisão).
3. Em `gitops/manifests/t3code/t3code.yaml`, mude a tag da `image`.
4. Push: o workflow publica a imagem e o ArgoCD troca o pod. Os dados em `/data` ficam.

## Operação
```bash
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code get pods,pvc,ingress,certificate'
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n t3code rollout restart deploy/t3code'   # reinicia (os dados ficam)
```

## Como saber que deu certo
- `kubectl -n t3code get pods` mostra o pod `Running` e `1/1` (a primeira subida leva um ou dois minutos: o `t3` baixa o seu executável do GitHub), o PVC `Bound` e o `certificate` `READY=True`.
- `https://t3.eduardofontana.dev` abre com a VPN ligada e **não** abre fora dela.
- Uma conversa com o Claude Code e outra com o Codex rodam e continuam depois de `rollout restart` (logins e projetos permanecem).

**Verificado até agora (sem o cluster):** a imagem foi construída e testada localmente em `amd64` (as versões fixadas, UID 1000, e `t3 serve` responde `200` na porta 3773 depois de baixar o seu executável; uso de memória ocioso de ~930 MiB). **Ainda não verificado:** o build em `arm64` (só o CI faz), o acesso pelo Traefik com WebSocket, o app hospedado `app.t3.codes` falando com o nosso domínio, o navegador embutido, e o consumo com agentes rodando.

## Se der errado
| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Pod em `ImagePullBackOff` / `unauthorized` | Falta o Secret `ghcr-pull` na namespace `t3code`, ou o token expirou | Rode o `create-pull-secret.sh` de novo ([Imagem privada e tokens](imagem-privada-e-tokens.md)) |
| `exec format error` | Imagem `amd64` | A imagem precisa ser `linux/arm64`; refaça o workflow |
| Pod `Running` mas não passa de `0/1` por minutos | Primeira subida baixando o executável, ou sem saída para `github.com` | `kubectl -n t3code logs deploy/t3code` (cuidado com o token de pareamento no log); confira a NetworkPolicy |
| Pod `OOMKilled` | Passou do limit de 6Gi (muitos agentes em paralelo) | Suba o limit em `t3code.yaml` ou reduza os agentes simultâneos |
| Endereço não abre | VPN desligada, registro `A` ausente ou com proxy ligado, ou certificado pendente | [Expor com domínio](expor-com-dominio.md), [Domínio e certificados](../rede-e-certificados/dominio-e-certificados.md) |
| Abre, mas a interface não conecta | WebSocket barrado, ou a NetworkPolicy bloqueando o Traefik | Veja os logs do Traefik e confira o `ingress` da NetworkPolicy |
| Agente pede login de novo | Volume novo ou apagado | Refaça o login dos agentes (passo 5) |

## Veja também
- [Imagem privada e tokens](imagem-privada-e-tokens.md)
- [Expor com domínio](expor-com-dominio.md)
- [Solução de problemas](../suporte/solucao-de-problemas.md)
- [Como o GitOps funciona](../gitops/como-funciona.md)
- Documentação do projeto: [remote access](https://github.com/pingdotgg/t3code/blob/main/docs/user/remote-access.md) e [CLI](https://github.com/pingdotgg/t3code/blob/main/docs/user/cli.md)
