# Funções comuns de create-external-access.sh e switch-dns.sh (carregado por eles; não rode sozinho).
# shellcheck shell=bash
NS=langfuse
SECRET=langfuse-tunnel
TUNNEL=langfuse
ZONE=eduardofontana.dev
HOST=langfuse.panorama.$ZONE
API=${CLOUDFLARE_API:-https://api.cloudflare.com/client/v4} # só muda nos testes

for c in curl jq; do command -v "$c" >/dev/null || { echo "instale o $c" >&2; exit 1; }; done

read_token() { # token da API pela entrada padrão, ou perguntado sem mostrar
  if [[ -t 0 ]]; then read -rsp 'Token da API da Cloudflare: ' CF; echo; else read -r CF || true; fi
  [[ $CF =~ ^[A-Za-z0-9_-]+$ ]] || { echo "token vazio ou em formato inesperado; nada foi alterado" >&2; exit 1; }
}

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

find_zone() { # define ZONE_ID e ACCOUNT
  local r
  r=$(cf GET "/zones?name=$ZONE")
  ZONE_ID=$(jq -r '.result[0].id // empty' <<<"$r")
  ACCOUNT=$(jq -r '.result[0].account.id // empty' <<<"$r")
  [[ -n $ZONE_ID && -n $ACCOUNT ]] || { echo "o token não enxerga a zona $ZONE; nada foi alterado" >&2; exit 1; }
}
