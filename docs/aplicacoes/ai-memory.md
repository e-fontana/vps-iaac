# ai-memory

> **Resumo:** a [ai-memory](https://github.com/akitaonrails/ai-memory) guarda a memória de longo prazo dos agentes de código (Claude Code e outros). Aqui ela roda na VPS, em `https://memory.eduardofontana.dev` (só pela VPN), e todos os computadores leem e gravam no mesmo lugar.
> **Para quem:** quem vai instalar, conectar um computador, fazer backup ou diagnosticar. **Dificuldade:** intermediária.
> **Palavras-chave:** ai-memory, memória, agentes, claude code, hooks, mcp, .ai-memory.toml, allowlist, backup, token, forbidden host.

## O que é e onde fica
- Namespace `ai-memory`, **1 réplica** da imagem oficial `akitaonrails/ai-memory`, com versão fixa. O SQLite aceita um servidor só: nunca aumente as réplicas nem sincronize a pasta de dados entre máquinas.
- **Computadores:** `https://memory.eduardofontana.dev`, pela VPN.
- **T3 Code da VPS:** `http://ai-memory.ai-memory.svc.cluster.local:49374`, direto pelo cluster (o pod do T3 Code não alcança a VPN).
- Dados em `/data`, num volume `local-path` (disco da VPS). O SQLite precisa de disco local; o S3 (SeaweedFS) recebe só o **backup diário**.
- **Sem LLM:** nenhuma chave de provedor. A busca por significado roda no próprio pod, com um modelo multilíngue.
- Código: `gitops/groups/workloads/ai-memory.yaml` (Application **automática**) e `gitops/manifests/ai-memory/`.

### Segurança
- Um **token único** (Secret `ai-memory-auth`) dá acesso total: quem o tem lê e apaga tudo. No T3 Code, todos os agentes do pod conseguem lê-lo.
- A captura guarda pedidos, comandos e resultados das sessões. A ai-memory remove credenciais óbvias, mas não garante remover todas: trate os dados e os backups como confidenciais.
- Use `--capture-mode allowlist`: só repositórios com `.ai-memory.toml` são capturados.
- Separe os contextos por `workspace` (ex.: `sanar`, `pessoal`). Isso organiza, mas **não isola**: o mesmo token lê todos. É uma escolha do usuário (28/12/2026): só ele acessa, e os agentes pessoais podem ler a memória do trabalho.

## Instalar
1. **Secrets, antes do push:** o token de acesso e o bucket do backup (Secret `ai-memory-s3`):
   ```bash
   ssh ubuntu@100.95.76.83 'bash -s' < templates/ai-memory/create-secret.sh
   ssh ubuntu@100.95.76.83 'bash -s -- ai-memory ai-memory' < templates/seaweedfs/new-bucket.sh
   ```
2. **DNS:** na Cloudflare, registro `A` `memory` → `100.95.76.83`, com o **proxy desligado** ([Expor com domínio](expor-com-dominio.md)).
3. **Push** dos manifests na `main`. O ArgoCD aplica sozinho.
4. **Reinicie uma vez**, depois de alguns minutos. O modelo de busca (~470 MB) baixa em segundo plano na primeira subida e só vale a partir do reinício seguinte:
   ```bash
   ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n ai-memory rollout restart deploy/ai-memory'
   ```

## Conectar um computador
Com a VPN ligada. Os comandos são de bash (no fish, rode `bash` antes). O token vai direto do cluster para a variável, sem aparecer na tela.

1. Instale o cliente: `curl -fsSL https://github.com/akitaonrails/ai-memory/releases/latest/download/install.sh | sh`
   (Windows, no PowerShell: `irm https://github.com/akitaonrails/ai-memory/releases/latest/download/install.ps1 | iex`).
   **Não rode `ai-memory setup`:** ele cria um servidor local, separado deste.
2. Carregue o endereço e o token:
   ```bash
   export AI_MEMORY_SERVER_URL=https://memory.eduardofontana.dev
   export AI_MEMORY_AUTH_TOKEN="$(ssh ubuntu@100.95.76.83 "sudo k3s kubectl -n ai-memory get secret ai-memory-auth -o jsonpath='{.data.AI_MEMORY_AUTH_TOKEN}'" | base64 -d)"
   ```
3. Ligue o Claude Code:
   ```bash
   ai-memory install-hooks --agent claude-code --capture-mode allowlist --apply
   ai-memory install-mcp --client claude-code --apply
   ```
4. Reinicie o Claude Code.

**O computador já usa outro servidor (ex.: o do ufba.app)?** O passo 3 trocaria o servidor padrão dele. Registre este como um perfil, no lugar do `install-hooks`:
```bash
printf '%s\n' "$AI_MEMORY_AUTH_TOKEN" | ai-memory server add vps --url "$AI_MEMORY_SERVER_URL" --root ~/dev --auth-token-stdin
```
Nos repositórios que devem vir para cá, acrescente `server = "vps"` ao `.ai-memory.toml`. Os perfis valem para a captura; o MCP continua no servidor configurado nele.

**T3 Code da VPS:** entregue o token ao pod, sem exibi-lo, e siga os passos 1 a 3 dentro dele com o endereço do cluster:
```bash
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n ai-memory get secret ai-memory-auth -o jsonpath="{.data.AI_MEMORY_AUTH_TOKEN}" | base64 -d | sudo k3s kubectl -n t3code exec -i deploy/t3code -- sh -c "umask 077; cat > /data/home/.ai-memory-token"'
```

### Escolher o que é capturado
Na raiz de cada repositório, um `.ai-memory.toml`:
```toml
workspace = "pessoal"   # ou "sanar"
project = "painelrh-server"
```

## Backup
**Automático, no S3 da VPS:** o CronJob `ai-memory-backup` roda todo dia às 4h (horário da Bahia) e grava no bucket `ai-memory`: `diario/<1..7>.tar.gz` (dia da semana, 1 = segunda) e, no dia 1, `mensal/<01..12>.tar.gz`. Cada arquivo sobrescreve o do ciclo anterior. Para rodar na hora:
```bash
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n ai-memory create job --from=cronjob/ai-memory-backup backup-manual'
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n ai-memory logs job/backup-manual -c upload'   # "enviado: diario/..."
```
> O SeaweedFS fica no **mesmo disco** da VPS. Isso cobre erro, atualização ruim e volume apagado, **não a perda da VPS**. Guarde também uma cópia fora dela.

**Fora da VPS:** de um computador conectado (com as variáveis do passo 2):
```bash
ai-memory backup --to ~/ai-memory-$(date +%F).tar.gz
```
Traz a wiki, com o histórico git, e o banco. **Não** traz o token.

**Restaurar:** `ai-memory restore --from <arquivo> --data-dir <pasta> --force`, com o servidor parado. No cluster é preciso pausar o ArgoCD (`argocd.argoproj.io/skip-reconcile=true` na Application), senão ele religa o pod, e usar um pod temporário com o volume. **Esse procedimento no cluster não foi testado.**

## Atualizar
Mude a tag em `ai-memory.yaml` **e** em `backup.yaml` (`gitops/manifests/ai-memory/`) e faça push. Faça um backup antes: o banco é migrado ao subir. Atualize também os clientes.

## Como saber que deu certo
```bash
ssh ubuntu@100.95.76.83 'sudo k3s kubectl -n ai-memory get pods,pvc,certificate'
curl -s -o /dev/null -w '%{http_code}\n' https://memory.eduardofontana.dev/healthz   # 200, com a VPN
ai-memory status                                                                     # num computador conectado
```

**Verificado fora do cluster (28/12/2026, binário oficial 3.8.4, `arm64`):** token obrigatório (`401` sem ele), host desconhecido recusado (`403`), busca em português com o modelo multilíngue, captura só com marcador, `install-hooks` e `install-mcp` num `HOME` de teste, backup e subida de um servidor novo com o conteúdo extraído dele. O envio do backup foi testado contra um SeaweedFS 4.51 real, fora do cluster: o arquivo baixado é idêntico ao enviado, e uma chave errada faz o Job falhar. O `create-secret.sh` foi testado com um `kubectl` falso.
**Não verificado:** a execução no cluster (imagem, probes, NetworkPolicies, certificado, CronJob), o cliente no Windows, os perfis (`server add`) e o comando `ai-memory restore`.

## Se der errado
| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Pod em `CreateContainerConfigError` | Falta o Secret `ai-memory-auth` | Rode o `create-secret.sh` |
| `403 forbidden host` | O endereço usado não está em `AI_MEMORY_ALLOWED_HOSTS` | Acrescente-o em `ai-memory.yaml` |
| `401` | Token diferente do Secret | Refaça os passos 2 e 3 |
| Nada é capturado | Falta `.ai-memory.toml`, ou o Claude Code não foi reiniciado | Crie o marcador; rode `ai-memory doctor` no repositório |
| Busca só acha palavras exatas | O modelo ainda não foi carregado | Reinicie o pod (passo 4 de *Instalar*) |
| Job de backup em `CreateContainerConfigError` | Falta o Secret `ai-memory-s3` | Rode o `new-bucket.sh` (passo 1 de *Instalar*) |
| Pod `OOMKilled` | Passou do limite de 2Gi | Suba o limite, ou use o modelo menor (retire `AI_MEMORY_EMBEDDING_MODEL`) |

## Veja também
- [T3 Code](t3code.md) · [Expor com domínio](expor-com-dominio.md) · [Solução de problemas](../suporte/solucao-de-problemas.md)
