#!/usr/bin/env bash
# Abre o Langfuse (e só ele) para a internet, por um Cloudflare Tunnel com login do Cloudflare Access.
# Lê o token da API da Cloudflare da entrada padrão (ou pergunta, sem mostrar). Nenhum segredo é impresso.
#
# Uso (no seu computador, com a VPN ligada), com os e-mails que podem abrir a interface:
#   KUBECTL="ssh ubuntu@100.95.76.83 sudo k3s kubectl" \
#     templates/langfuse/create-external-access.sh voce@exemplo.com colega@exemplo.com
#
# Precisa de: curl, jq e, na Cloudflare:
#   - Zero Trust ativado (one.dash.cloudflare.com; o plano Free serve) com um método de login, ex.: One-time PIN
#   - um token de API (My Profile > API Tokens > Custom token), que pode ser apagado depois, com as permissões:
#       Account: Cloudflare Tunnel Edit; Access: Apps and Policies Edit;
#                Access: Organizations, Identity Providers, and Groups Read
#       Zone (só eduardofontana.dev): Zone Read; DNS Edit
#
# O que cria, nesta ordem (o DNS por último: antes dele nada fica acessível):
#   1. Access "Langfuse API"  <host>/api/public  sem login (o Langfuse exige a chave do projeto)
#   2. Access "Langfuse"      <host>             só os e-mails informados
#   3. Túnel "langfuse" e suas rotas; fora de /api/public, o cloudflared também recusa quem não passou pelo Access
#   4. Secret langfuse-tunnel (chave token) na namespace langfuse
#   5. Registro DNS <host> -> túnel
#
# Se algo com esses nomes já existir, aborta sem alterar nada. Se falhar no meio, desfaz o que criou.
# Desfazer: apague na Cloudflare o registro DNS, o túnel e as duas aplicações do Access, e no cluster
#   kubectl -n langfuse delete secret langfuse-tunnel
set -euo pipefail

NS=langfuse
SECRET=langfuse-tunnel
TUNNEL=langfuse
ZONE=eduardofontana.dev
HOST=langfuse.$ZONE
KUBECTL=${KUBECTL:-"sudo k3s kubectl"}
API=${CLOUDFLARE_API:-https://api.cloudflare.com/client/v4} # só muda nos testes

(($#)) || { echo "informe ao menos um e-mail autorizado (veja o uso no topo do arquivo)" >&2; exit 1; }
for e in "$@"; do
  [[ $e =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || { echo "e-mail inválido: $e" >&2; exit 1; }
done
for c in curl jq; do command -v "$c" >/dev/null || { echo "instale o $c" >&2; exit 1; }; done

if [[ -t 0 ]]; then read -rsp 'Token da API da Cloudflare: ' CF; echo; else read -r CF || true; fi
[[ $CF =~ ^[A-Za-z0-9_-]+$ ]] || { echo "token vazio ou em formato inesperado; nada foi criado" >&2; exit 1; }

# cf <método> <caminho>, com o JSON (se houver) no 3º argumento. Só devolve o corpo se a Cloudflare disser "success".
# O token vai por descritor de arquivo: não aparece na lista de processos.
cf() {
  local out args=(-sS -m 30 -X "$1" -H 'Content-Type: application/json')
  [[ -z ${3:-} ]] || args+=(--data-binary "$3")
  out=$(curl "${args[@]}" -H @<(printf 'Authorization: Bearer %s\n' "$CF") "$API$2" </dev/null) || return 1
  if [[ $(jq -r '.success' <<<"$out" 2>/dev/null) != true ]]; then
    echo "a Cloudflare recusou $1 ${2%%\?*}: $(jq -r '[.errors[]? | "\(.code) \(.message)"] | join("; ")' <<<"$out" 2>/dev/null)" >&2
    return 1
  fi
  printf '%s' "$out"
}

# --- Conferências (somente leitura) ---
R=$(cf GET "/zones?name=$ZONE")
ZONE_ID=$(jq -r '.result[0].id // empty' <<<"$R")
ACCOUNT=$(jq -r '.result[0].account.id // empty' <<<"$R")
[[ -n $ZONE_ID && -n $ACCOUNT ]] || { echo "o token não enxerga a zona $ZONE; nada foi criado" >&2; exit 1; }

R=$(cf GET "/accounts/$ACCOUNT/access/organizations") || { echo "ative o Zero Trust na Cloudflare e confira as permissões do token; nada foi criado" >&2; exit 1; }
TEAM=$(jq -r '.result.auth_domain // empty' <<<"$R")
TEAM=${TEAM%.cloudflareaccess.com}
[[ -n $TEAM ]] || { echo "o Zero Trust ainda não tem um nome de equipe; nada foi criado" >&2; exit 1; }
R=$(cf GET "/accounts/$ACCOUNT/access/identity_providers")
[[ $(jq '.result | length' <<<"$R") -gt 0 ]] || { echo "o Zero Trust não tem método de login (ative o One-time PIN); nada foi criado" >&2; exit 1; }

EXISTING=()
R=$(cf GET "/accounts/$ACCOUNT/cfd_tunnel?name=$TUNNEL&is_deleted=false")
[[ $(jq '.result | length' <<<"$R") == 0 ]] || EXISTING+=("túnel $TUNNEL")
R=$(cf GET "/accounts/$ACCOUNT/access/apps?per_page=1000")
[[ $(jq --arg h "$HOST" '[.result[] | (.domain // empty), (.destinations[]?.uri // empty) | select(. == $h or startswith($h + "/"))] | length' <<<"$R") == 0 ]] ||
  EXISTING+=("aplicação do Access para $HOST")
R=$(cf GET "/zones/$ZONE_ID/dns_records?name=$HOST")
[[ $(jq '.result | length' <<<"$R") == 0 ]] || EXISTING+=("registro DNS $HOST")
$KUBECTL create namespace "$NS" --dry-run=client -o yaml </dev/null | $KUBECTL apply -f - >/dev/null
R=$($KUBECTL -n "$NS" get secret "$SECRET" --ignore-not-found -o name </dev/null)
[[ -z $R ]] || EXISTING+=("Secret $SECRET")
if ((${#EXISTING[@]})); then
  printf 'já existe: %s\n' "${EXISTING[@]}" >&2
  echo "nada foi alterado" >&2
  exit 1
fi

# --- Criação ---
DONE=no APP_API='' APP_UI='' TUNNEL_ID='' SECRET_TRIED=no DNS_ID=''
undo() {
  [[ $DONE == yes ]] && return
  echo "falhou; desfazendo o que esta execução criou" >&2
  [[ -z $DNS_ID ]] || cf DELETE "/zones/$ZONE_ID/dns_records/$DNS_ID" >/dev/null || echo "apague à mão: registro DNS $HOST" >&2
  [[ $SECRET_TRIED == no ]] || $KUBECTL -n "$NS" delete secret "$SECRET" --ignore-not-found </dev/null >/dev/null || echo "apague à mão: Secret $SECRET" >&2
  [[ -z $TUNNEL_ID ]] || cf DELETE "/accounts/$ACCOUNT/cfd_tunnel/$TUNNEL_ID" >/dev/null || echo "apague à mão: túnel $TUNNEL" >&2
  local a
  for a in $APP_UI $APP_API; do
    cf DELETE "/accounts/$ACCOUNT/access/apps/$a" >/dev/null || echo "apague à mão: aplicação do Access $a" >&2
  done
}
trap undo EXIT

BODY=$(jq -n --arg h "$HOST" '{name: "Langfuse API", type: "self_hosted", app_launcher_visible: false,
  domain: ($h + "/api/public"), destinations: [{type: "public", uri: ($h + "/api/public")}],
  policies: [{name: "API pública (o Langfuse exige a chave)", decision: "bypass", precedence: 1, include: [{everyone: {}}]}]}')
R=$(cf POST "/accounts/$ACCOUNT/access/apps" "$BODY")
APP_API=$(jq -er '.result.id' <<<"$R")

BODY=$(jq -n --arg h "$HOST" '{name: "Langfuse", type: "self_hosted", session_duration: "168h",
  domain: $h, destinations: [{type: "public", uri: $h}],
  policies: [{name: "Pessoas autorizadas", decision: "allow", precedence: 1, include: [$ARGS.positional[] | {email: {email: .}}]}]}' --args "$@")
R=$(cf POST "/accounts/$ACCOUNT/access/apps" "$BODY")
APP_UI=$(jq -er '.result.id' <<<"$R")
AUD=$(jq -er '.result.aud' <<<"$R")

R=$(cf POST "/accounts/$ACCOUNT/cfd_tunnel" "$(jq -n --arg n "$TUNNEL" '{name: $n, config_src: "cloudflare"}')")
TUNNEL_ID=$(jq -er '.result.id' <<<"$R")

BODY=$(jq -n --arg h "$HOST" --arg team "$TEAM" --arg aud "$AUD" --arg s "http://langfuse-web.$NS.svc.cluster.local:80" '{config: {ingress: [
  {hostname: $h, path: "^/api/public(/|$)", service: $s},
  {hostname: $h, service: $s, originRequest: {access: {required: true, teamName: $team, audTag: [$aud]}}},
  {service: "http_status:404"}]}}')
cf PUT "/accounts/$ACCOUNT/cfd_tunnel/$TUNNEL_ID/configurations" "$BODY" >/dev/null

R=$(cf GET "/accounts/$ACCOUNT/cfd_tunnel/$TUNNEL_ID/token")
TOKEN=$(jq -er '.result | strings' <<<"$R")
SECRET_TRIED=yes
printf 'token=%s\n' "$TOKEN" | $KUBECTL -n "$NS" create secret generic "$SECRET" --from-env-file=/dev/stdin >/dev/null

R=$(cf POST "/zones/$ZONE_ID/dns_records" "$(jq -n --arg h "$HOST" --arg t "$TUNNEL_ID.cfargotunnel.com" \
  '{type: "CNAME", name: $h, content: $t, proxied: true, comment: "Langfuse na VPS (Cloudflare Tunnel)"}')")
DNS_ID=$(jq -er '.result.id' <<<"$R")

DONE=yes
echo "Acesso externo criado: https://$HOST"
echo "  interface: $# e-mail(s) autorizado(s) no Cloudflare Access; /api/public: chave do Langfuse"
echo "  Secret '$SECRET' na namespace '$NS'. O endereço só responde depois do Sync no ArgoCD."
