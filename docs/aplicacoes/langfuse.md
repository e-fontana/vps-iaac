# Langfuse

> **Resumo:** o que é o Langfuse, como ele roda na VPS e o passo a passo para trazê-lo do Railway sem perder dados.
> **Para quem:** quem vai fazer a migração ou cuidar do Langfuse depois. **Dificuldade:** avançada (a ordem dos passos importa).
> **Palavras-chave:** langfuse, prompts, traces, ia, panorama, railway, migração, clickhouse, acesso externo, cloudflare tunnel, cloudflare access, LANGFUSE_BASE_URL, migrate-data.sh, create-secrets.sh, create-external-access.sh, switch-dns.sh, certificado.

> **O que foi testado:** os manifests foram validados contra o esquema do Kubernetes. A cópia foi testada fora do cluster, com o
> esquema real do Langfuse 4.104.0: Postgres 18 → 17 e ClickHouse 26.4.5.143 → S3 → ClickHouse. Os scripts do acesso externo foram testados
> com uma API falsa da Cloudflare, e as rotas do túnel com o `cloudflared` real. **Não foi testado:** nada no cluster, a Cloudflare de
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
`https://langfuse.panorama.eduardofontana.dev` é o **mesmo endereço que já existia no Railway** e abre com ou sem VPN. É o **único** serviço da VPS na internet; os outros continuam só na VPN.

| Caminho | Quem usa | O que protege |
|---|---|---|
| `/api/public` | O `server` do Panorama (no Railway, fora da VPN) e os SDKs | A chave do projeto, exigida pelo Langfuse |
| Todo o resto (interface) | O time | O login do **Cloudflare Access** (só os e-mails autorizados) e depois a conta do Langfuse |

Quem faz isso é um **Cloudflare Tunnel**: o pod `langfuse-tunnel` se conecta à Cloudflare de dentro para fora, e nenhuma porta é aberta na
Oracle. Uma NetworkPolicy só deixa esse pod falar com o `langfuse-web`: uma rota para outro serviço, criada por engano, não funciona.
O tráfego passa pela Cloudflare, que termina o HTTPS.

**Certificado:** o gratuito da Cloudflare cobre `x.eduardofontana.dev`, mas não `langfuse.panorama.eduardofontana.dev` (dois níveis). Por
isso o endereço precisa do **Advanced Certificate Manager**, um adicional pago por mês. Se ele for cancelado, o endereço para de abrir.

**Liberar ou remover uma pessoa:** Cloudflare Zero Trust → *Access* → *Applications* → **Langfuse** → *Policies*. Quem é novo também
precisa de um convite no próprio Langfuse, porque o cadastro aberto está desligado.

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

**2. Acesso externo** (Cloudflare). Nada disto muda o endereço no ar: o DNS continua no Railway até a virada.
1. **Certificado:** na zona, *SSL/TLS → Edge Certificates → Order Advanced Certificate* (pago), com `eduardofontana.dev` e
   `langfuse.panorama.eduardofontana.dev`. Espere ficar *Active*.
2. **Login:** em [one.dash.cloudflare.com](https://one.dash.cloudflare.com), ative o Zero Trust (o plano Free serve) e confirme que há um
   método de login, como o **One-time PIN** (código por e-mail).
3. **Token:** crie em *My Profile → API Tokens → Custom token*. As permissões estão no topo do script. Guarde-o até o fim da virada.
4. Rode com o e-mail de cada pessoa que abre a interface. Ele pergunta o token sem mostrá-lo:
```bash
templates/langfuse/create-external-access.sh voce@exemplo.com colega@exemplo.com
```
O script cria o login, o túnel e o Secret `langfuse-tunnel`.

**3. Subir só os bancos:** com o PR no `main`, clique em **Sync** na Application `langfuse`. Web e worker ficam com 0 réplicas de propósito.
```bash
$KUBECTL -n langfuse get pods    # clickhouse, redis e tunnel Running
```

**4. Ensaio** (com o Railway no ar; diferenças pequenas de contagem são normais)
```bash
templates/langfuse/migrate-data.sh
$KUBECTL -n langfuse scale deploy langfuse-web langfuse-worker --replicas=1
$KUBECTL -n langfuse get pods -w
```
O endereço ainda é o do Railway, então confira por dentro do cluster. O script já comparou as contagens das tabelas:
```bash
$KUBECTL -n langfuse exec deploy/langfuse-web -- wget -qO- http://127.0.0.1:3000/api/public/health   # {"status":"OK","version":"4.104.0"}
$KUBECTL -n langfuse logs deploy/langfuse-worker --tail=50                                            # sem erros repetidos
```
O login e a interface pelo endereço público só são vistos na virada. Se algo falhar lá, volte com `switch-dns.sh railway`.
Não apague traces no ensaio: o bucket é o mesmo do Railway. Depois, desligue:
```bash
$KUBECTL -n langfuse scale deploy langfuse-web langfuse-worker --replicas=0
```

**5. Virada** (alguns minutos sem Langfuse: o `server` usa os prompts locais, e os traces desse intervalo se perdem)
1. No Railway, remova o deployment ativo de `langfuse` e depois o de `langfuse-worker`. **Deixe o ClickHouse e o Postgres no ar.**
2. Cópia definitiva: `templates/langfuse/migrate-data.sh --substituir`. As contagens têm de ser **iguais**.
3. Em `gitops/manifests/langfuse/langfuse.yaml`, mude as duas `replicas: 0` para `1`, faça o push e o *Sync*.
4. Com os pods prontos, troque o DNS (o script confere antes o certificado, o login e o túnel):
```bash
templates/langfuse/switch-dns.sh vps
```
5. Espere uns minutos e faça as conferências de [Como saber que deu certo](#como-saber-que-deu-certo).

O `LANGFUSE_BASE_URL` do `server`, as chaves e o endereço do MCP **não mudam**.

**6. Limpeza, depois de uns 7 dias sem problemas.** Isto não tem volta:
- No Railway, apague `langfuse`, `langfuse-worker`, `ClickHouse` e o volume dele. **Não apague o bucket `langfuse-storage`** (só a pasta `migracao-vps/`).
- Na VPS: `$KUBECTL -n langfuse delete secret langfuse-source`. Na Cloudflare, apague o token de API.

### Voltar atrás
Antes da limpeza: refaça o deploy do `langfuse` e do `langfuse-worker` no Railway e rode `templates/langfuse/switch-dns.sh railway`. O que
chegou à VPS depois da virada não volta junto.

## Como saber que deu certo
- Sem VPN, a API responde e a interface manda para o login:
```bash
curl https://langfuse.panorama.eduardofontana.dev/api/public/health     # {"status":"OK","version":"4.104.0"}
curl -sI https://langfuse.panorama.eduardofontana.dev/ | head -n 3      # 302 para <equipe>.cloudflareaccess.com
```
- No navegador, depois do login da Cloudflare e da sua conta, os prompts e os traces antigos aparecem.
- Uma conversa nova com a IA do Panorama aparece em *Traces*, e o log do `server` não mostra "usando fallback local".
- Numa janela anônima, o endereço pede o login da Cloudflare **antes** de mostrar o Langfuse, e um e-mail não autorizado não entra.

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
| Erro de certificado (`ERR_SSL_VERSION_OR_CIPHER_MISMATCH`) | Falta o certificado avançado para o endereço (passo 2), ou ele foi cancelado. |
| Erro 1033 ou 530 da Cloudflare | O túnel está desconectado: `$KUBECTL -n langfuse logs deploy/langfuse-tunnel`. |
| Erro 502 | O túnel está no ar, mas o `langfuse-web` não (normal com 0 réplicas). |
| A interface responde 403 depois do login | A aplicação do Access foi recriada e o `audTag` da rota do túnel ficou antigo: atualize-o em *Networks → Tunnels*. |
| O `server` recebe uma página HTML ou 403 em `/api/public` | Falta a aplicação "Langfuse API" (*bypass*) no Access, ou o *Bot Fight Mode* da zona barrou o Railway (veja *Security → Events*). |
| O código do login não chega | O e-mail não está na política, ou caiu no spam. |
| `langfuse-clickhouse` com `MEMORY_LIMIT_EXCEEDED` | Suba `max_server_memory_usage` e o limite do contêiner juntos. |
| `OOMKilled` | Falta de memória: veja o uso no Grafana. |

## Veja também
- [Postgres compartilhado](../servicos/postgres.md) · [Acesso pela VPN](../infraestrutura/acesso-pela-vpn.md) · [Expor com domínio](expor-com-dominio.md) · [Solução de problemas](../suporte/solucao-de-problemas.md)
