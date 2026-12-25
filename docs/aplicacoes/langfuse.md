# Langfuse

> **Resumo:** o que é o Langfuse, como ele roda na VPS e o passo a passo para trazê-lo do Railway sem perder dados.
> **Para quem:** quem vai fazer a migração ou cuidar do Langfuse depois. **Dificuldade:** avançada (a ordem dos passos importa).
> **Palavras-chave:** langfuse, prompts, traces, ia, panorama, railway, migração, clickhouse, acesso externo, cloudflare tunnel, LANGFUSE_BASE_URL, migrate-data.sh, create-secrets.sh, create-external-access.sh.

> **O que foi testado:** os manifests foram validados contra o esquema do Kubernetes. A cópia foi testada fora do cluster, com o
> esquema real do Langfuse 4.104.0: Postgres 18 → 17 e ClickHouse 26.4.5.143 → S3 → ClickHouse. O script do acesso externo foi testado
> com uma API falsa da Cloudflare, e a rota do túnel com o `cloudflared` real. **Não foi testado:** nada no cluster, a Cloudflare de
> verdade, o bucket do Railway como destino do backup e os dados reais. Por isso existe o **ensaio** (passo 4).

## O que é e onde fica
O Langfuse guarda os *traces* da IA do Panorama e os **prompts** que o `server` lê. Fica na namespace `langfuse`:

| Peça | Para que serve | Limite de memória |
|---|---|---|
| `langfuse-web` | Interface e API | 1,5 Gi |
| `langfuse-worker` | Processa as filas | 1,5 Gi |
| `langfuse-clickhouse` | Guarda os traces | 2 Gi |
| `langfuse-redis` | Filas (Redis só dele) | 384 Mi |
| `langfuse-tunnel` | Acesso externo (`cloudflared`) | 192 Mi |
| Postgres compartilhado | Contas, projetos, chaves e prompts (banco `langfuse`) | já existia |
| Bucket `langfuse-storage`, **no Railway** | Eventos brutos e mídia. Continua lá: custa centavos | nenhum |

No Railway o conjunto usava cerca de 2,7 GB. A VPS tinha uns 7 GB livres, mas o T3 Code pode usar até 6 Gi: com os dois no pico, falta memória.

### Acesso externo
`https://langfuse.eduardofontana.dev` abre com ou sem VPN. É o **único** serviço da VPS na internet; os outros continuam só na VPN.

| Caminho | Quem usa | O que protege |
|---|---|---|
| `/api/public` | O `server` do Panorama (no Railway, fora da VPN) e os SDKs | A chave do projeto, exigida pelo Langfuse |
| Todo o resto (interface) | O time | A conta do Langfuse. O cadastro aberto está desligado |

A tela de login fica visível para qualquer pessoa na internet, como já era no Railway. Por isso: senhas fortes e Langfuse atualizado.

Quem faz isso é um **Cloudflare Tunnel**: o pod `langfuse-tunnel` se conecta à Cloudflare de dentro para fora, e nenhuma porta é aberta na
Oracle. O nome tem um nível só porque o certificado gratuito da Cloudflare não cobre `langfuse.panorama.eduardofontana.dev`.
Uma NetworkPolicy só deixa esse pod falar com o `langfuse-web`: uma rota para outro serviço, criada por engano, não funciona.
O tráfego passa pela Cloudflare, que termina o HTTPS.

**Liberar ou remover uma pessoa:** no próprio Langfuse, em *Settings → Members*. Com o cadastro desligado, o convite só funciona para quem
**já tem conta**. Para alguém novo: mude `AUTH_DISABLE_SIGNUP` para `"false"` em `gitops/manifests/langfuse/langfuse.yaml`, faça o push e o *Sync*,
reinicie com `$KUBECTL -n langfuse rollout restart deploy/langfuse-web`, espere a pessoa criar a conta e desfaça do mesmo jeito.
Nesse intervalo qualquer um pode criar conta, então seja breve.

**Quer um segundo login na frente?** Dá para acrescentar o Cloudflare Access (Zero Trust) depois, sem trocar o endereço. Deixe
`/api/public` fora dele, senão o `server` para de conseguir usar o Langfuse.

## Migração do Railway
Rode da raiz do repositório, com a VPN ligada e a CLI do Railway ligada ao projeto do Panorama. Os passos 1 a 4 não afetam o que está no ar.

**1. Secrets**
```bash
export KUBECTL="ssh ubuntu@100.95.76.83 sudo k3s kubectl"      # no fish: set -x KUBECTL "ssh ..."
ssh ubuntu@100.95.76.83 'bash -s -- langfuse langfuse langfuse-db' < templates/postgres/new-database.sh

# SOURCE_PG_HOST: Postgres no Railway > Settings > Networking > TCP Proxy. SOURCE_CLICKHOUSE_URL: domínio público do ClickHouse.
railway variable list --service langfuse --environment dev --kv |
  SOURCE_PG_HOST=<host:porta> SOURCE_CLICKHOUSE_URL=https://<domínio> templates/langfuse/create-secrets.sh
```

**2. Acesso externo** (Cloudflare)
1. Crie um token em [API Tokens](https://dash.cloudflare.com/?to=/:account/settings/profile/api-tokens) → *Create token* → *Start from scratch*:

   | Política | Permissão | Nível |
   |---|---|---|
   | Account | Cloudflare Tunnel | Edit |
   | Zone (só `eduardofontana.dev`) | Zone | Read |
   | Zone (só `eduardofontana.dev`) | DNS | Edit |

2. Rode o script. Ele pergunta o token sem mostrá-lo:
```bash
templates/langfuse/create-external-access.sh
```
3. Apague o token.

O script cria o túnel, o Secret `langfuse-tunnel` e o DNS. Não crie o registro `A` das outras aplicações para este endereço.

**3. Subir só os bancos:** com o PR no `main`, clique em **Sync** na Application `langfuse`. Numa instalação nova, deixe antes web e
worker com `replicas: 0` em `gitops/manifests/langfuse/langfuse.yaml`, até os dados serem copiados.
```bash
$KUBECTL -n langfuse get pods    # clickhouse, redis e tunnel Running
```

**4. Ensaio** (com o Railway no ar; diferenças pequenas de contagem são normais)
```bash
templates/langfuse/migrate-data.sh
$KUBECTL -n langfuse scale deploy langfuse-web langfuse-worker --replicas=1
$KUBECTL -n langfuse get pods -w
```
Confira **sem a VPN**:
```bash
curl https://langfuse.eduardofontana.dev/api/public/health     # {"status":"OK","version":"4.104.0"}
curl -s -o /dev/null -w '%{http_code}\n' https://langfuse.eduardofontana.dev/api/public/v2/prompts    # 401: sem a chave, a API recusa
```
Depois abra o endereço no navegador, entre com a sua conta e veja os prompts e os traces antigos.
Não apague traces no ensaio: o bucket é o mesmo do Railway. Depois, desligue:
```bash
$KUBECTL -n langfuse scale deploy langfuse-web langfuse-worker --replicas=0
```

**5. Virada** (alguns minutos sem Langfuse: o `server` usa os prompts locais, e os traces desse intervalo se perdem)
1. No Railway, remova o deployment ativo de `langfuse` e depois o de `langfuse-worker`. **Deixe o ClickHouse e o Postgres no ar.**
2. Na VPS, deixe `langfuse-web` e `langfuse-worker` com 0 réplicas (`scale`, como no ensaio) e espere os pods sumirem.
   Cópia definitiva: `templates/langfuse/migrate-data.sh --substituir`. As contagens têm de ser **iguais**.
3. Volte os dois para 1 réplica. O Git precisa ter `replicas: 1` nos dois, senão o próximo *Sync* desliga o Langfuse.
4. No serviço `server` do Railway, `LANGFUSE_BASE_URL=https://langfuse.eduardofontana.dev`. As chaves não mudam.
5. Se usa o MCP do Langfuse (`/api/public/mcp`), troque o endereço nele também. Avise o time: o antigo (`langfuse.panorama.eduardofontana.dev`) deixa de abrir.

**6. Limpeza, depois de uns 7 dias sem problemas.** Isto não tem volta:
- No Railway, apague `langfuse`, `langfuse-worker`, `ClickHouse` e o volume dele. **Não apague o bucket `langfuse-storage`** (só a pasta `migracao-vps/`).
- Na VPS: `$KUBECTL -n langfuse delete secret langfuse-source`. Na Cloudflare, apague o registro DNS `langfuse.panorama`.

### Voltar atrás
Antes da limpeza: volte `LANGFUSE_BASE_URL` para `https://langfuse.panorama.eduardofontana.dev` e refaça o deploy do `langfuse` e do
`langfuse-worker` no Railway. O que chegou à VPS depois da virada não volta junto.

## Como saber que deu certo
- `/api/public/health` responde `{"status":"OK","version":"4.104.0"}` sem VPN.
- Uma conversa nova com a IA do Panorama aparece em *Traces*, e o log do `server` não mostra "usando fallback local".
- Numa janela anônima, o endereço pede a conta do Langfuse e não oferece cadastro.

## Depois da migração
- **Sem backup automático:** Postgres e ClickHouse ficam no disco da VPS. Os prompts são o mais difícil de refazer.
- **Se a VPS cair,** o `server` continua com os prompts locais, sem registrar traces.
- **Atualizar:** mude a versão das **duas** imagens juntas, com backup antes. As migrações não voltam: não use versão mais antiga.

## Se der errado
| Sintoma | Causa provável |
|---|---|
| `CreateContainerConfigError` | Falta um Secret (passo 2). |
| Job do ClickHouse com `S3_ERROR` | O ClickHouse do Railway não gravou no bucket: confira as credenciais e o endpoint. Nada foi alterado na VPS. |
| Job do Postgres falhou | A carga é uma transação só: o destino ficou como estava. Veja o erro no log que o script mostra. |
| Erro 1033 ou 530 da Cloudflare | O túnel está desconectado: `$KUBECTL -n langfuse logs deploy/langfuse-tunnel`. |
| Erro 502 | O túnel está no ar, mas o `langfuse-web` não (normal com 0 réplicas). |
| O `server` recebe uma página HTML ou 403 em `/api/public` | O *Bot Fight Mode* da zona barrou o Railway (veja *Security → Events*). |
| `langfuse-clickhouse` com `MEMORY_LIMIT_EXCEEDED` | Suba `max_server_memory_usage` e o limite do contêiner juntos. |
| `OOMKilled` | Falta de memória: veja o uso no Grafana. |

## Veja também
- [Postgres compartilhado](../servicos/postgres.md) · [Acesso pela VPN](../infraestrutura/acesso-pela-vpn.md) · [Expor com domínio](expor-com-dominio.md) · [Solução de problemas](../suporte/solucao-de-problemas.md)
