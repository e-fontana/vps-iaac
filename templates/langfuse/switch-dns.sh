#!/usr/bin/env bash
# Troca para onde aponta langfuse.panorama.eduardofontana.dev: a VPS (Cloudflare Tunnel) ou, de volta, o Railway.
#
# Uso (no seu computador; não precisa da VPN):
#   templates/langfuse/switch-dns.sh vps        # na virada
#   templates/langfuse/switch-dns.sh railway    # para voltar atrás
#
# Pede o token da API da Cloudflare (o mesmo de create-external-access.sh) sem mostrá-lo; também aceita pela entrada padrão.
#
# "vps" só altera o DNS se: a Cloudflare já tem certificado para o endereço, as duas aplicações do Access existem e o
# túnel está conectado. O destino antigo fica anotado no comentário do registro, e é dele que o "railway" o recupera.
# É uma alteração só, no mesmo registro: não há instante sem DNS. Pode levar alguns minutos para valer em todo lugar.
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/cloudflare.sh"
EDGE=${CLOUDFLARE_EDGE:-www.cloudflare.com:443} # só muda nos testes
MARK='Langfuse na VPS; antes: '

TO=${1:-}
[[ $# == 1 && $TO =~ ^(vps|railway)$ ]] || { echo "uso: switch-dns.sh vps|railway" >&2; exit 1; }
read_token
find_zone

R=$(cf GET "/zones/$ZONE_ID/dns_records?name=$HOST")
[[ $(jq '.result | length' <<<"$R") == 1 && $(jq -r '.result[0].type' <<<"$R") == CNAME ]] ||
  { echo "esperava um único registro CNAME para $HOST; confira na Cloudflare. Nada foi alterado" >&2; exit 1; }
DNS_ID=$(jq -er '.result[0].id' <<<"$R")
NOW=$(jq -er '.result[0].content' <<<"$R")
COMMENT=$(jq -r '.result[0].comment // ""' <<<"$R")

if [[ $TO == railway ]]; then
  [[ $COMMENT == "$MARK"* ]] || { echo "o registro não tem o destino antigo anotado (hoje: $NOW). Nada foi alterado" >&2; exit 1; }
  OLD=${COMMENT#"$MARK"}
  cf PATCH "/zones/$ZONE_ID/dns_records/$DNS_ID" "$(jq -n --arg c "$OLD" '{type: "CNAME", content: $c, proxied: false, comment: ""}')" >/dev/null
  echo "$HOST -> $OLD (Railway)"
  exit 0
fi

R=$(cf GET "/accounts/$ACCOUNT/cfd_tunnel?name=$TUNNEL&is_deleted=false")
TUNNEL_ID=$(jq -r '.result[0].id // empty' <<<"$R")
[[ -n $TUNNEL_ID ]] || { echo "o túnel $TUNNEL não existe: rode antes create-external-access.sh. Nada foi alterado" >&2; exit 1; }
[[ $NOW != "$TUNNEL_ID.cfargotunnel.com" ]] || { echo "$HOST já aponta para a VPS; nada foi alterado"; exit 0; }
[[ $NOW != *.cfargotunnel.com ]] || { echo "$HOST aponta para outro túnel ($NOW). Nada foi alterado" >&2; exit 1; }
STATUS=$(jq -r '.result[0].status // "desconhecido"' <<<"$R")
[[ $STATUS =~ ^(healthy|degraded)$ ]] || { echo "o túnel não está conectado (status: $STATUS): veja o pod langfuse-tunnel. Nada foi alterado" >&2; exit 1; }

R=$(cf GET "/accounts/$ACCOUNT/access/apps?per_page=1000")
for uri in "$HOST" "$HOST/api/public"; do
  [[ $(jq --arg u "$uri" '[.result[] | select(.domain == $u or any(.destinations[]?; .uri == $u))] | length' <<<"$R") -gt 0 ]] ||
    { echo "falta a aplicação do Access para $uri: rode antes create-external-access.sh. Nada foi alterado" >&2; exit 1; }
done

# Basta o TLS fechar com um certificado válido para o nome; a resposta HTTP não importa.
curl -s -m 15 -o /dev/null --connect-to "$HOST:443:$EDGE" "https://$HOST/" </dev/null ||
  { echo "a Cloudflare ainda não tem certificado para $HOST (Advanced Certificate Manager). Nada foi alterado" >&2; exit 1; }

COMMENT="$MARK$NOW"
((${#COMMENT} <= 100)) || { echo "o destino atual não cabe no comentário do registro ($NOW). Nada foi alterado" >&2; exit 1; }
cf PATCH "/zones/$ZONE_ID/dns_records/$DNS_ID" \
  "$(jq -n --arg c "$TUNNEL_ID.cfargotunnel.com" --arg m "$COMMENT" '{type: "CNAME", content: $c, proxied: true, comment: $m}')" >/dev/null
echo "$HOST -> VPS. Para voltar: templates/langfuse/switch-dns.sh railway"
