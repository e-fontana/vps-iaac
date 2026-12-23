#!/usr/bin/env bash
# Cria os Secrets do Langfuse na namespace "langfuse", a partir das variáveis do Langfuse no Railway (lidas da
# entrada padrão, no formato CHAVE=valor). Nenhum valor é impresso.
#
# Uso (no seu computador, com a VPN ligada e o projeto do Panorama ligado à CLI do Railway):
#   railway variable list --service langfuse --environment dev --kv |
#     KUBECTL="ssh ubuntu@100.95.76.83 sudo k3s kubectl" \
#     SOURCE_PG_HOST=<host:porta do proxy TCP do Postgres no Railway> \
#     SOURCE_CLICKHOUSE_URL=<https://endereço público do ClickHouse no Railway> \
#     templates/langfuse/create-secrets.sh
#
# O que cria:
#   langfuse-app         NEXTAUTH_SECRET, SALT, ENCRYPTION_KEY, LANGFUSE_S3_* e e-mail, IGUAIS aos do Railway.
#                        SALT e ENCRYPTION_KEY não podem mudar: sem eles as chaves de API e os segredos salvos param de valer.
#   langfuse-clickhouse  usuário, senha NOVA (aleatória) e o mesmo nome de banco
#   langfuse-redis       senha NOVA (aleatória)
#   langfuse-source      acesso aos bancos do Railway, só para a migração (apague no fim)
# O Secret langfuse-db (DATABASE_URL) é de templates/postgres/new-database.sh.
#
# Se algum dos Secrets já existir, aborta sem alterar nada. Se falhar no meio, apaga os que criou.
# Desfazer: kubectl -n langfuse delete secret langfuse-app langfuse-clickhouse langfuse-redis langfuse-source
set -euo pipefail

NS=langfuse
KUBECTL=${KUBECTL:-"sudo k3s kubectl"}
: "${SOURCE_PG_HOST:?defina SOURCE_PG_HOST (host:porta do proxy TCP do Postgres no Railway)}"
: "${SOURCE_CLICKHOUSE_URL:?defina SOURCE_CLICKHOUSE_URL (https://... do ClickHouse no Railway)}"
[[ $SOURCE_PG_HOST =~ ^[a-z0-9.-]+:[0-9]+$ ]] || { echo "SOURCE_PG_HOST inválido (use host:porta)" >&2; exit 1; }
[[ $SOURCE_CLICKHOUSE_URL =~ ^https://[a-z0-9.-]+$ ]] || { echo "SOURCE_CLICKHOUSE_URL inválido (use https://host, sem barra no fim)" >&2; exit 1; }
[[ ! -t 0 ]] || { echo "passe as variáveis do Railway pela entrada padrão (veja o uso no topo do arquivo)" >&2; exit 1; }

ENV_IN=$(cat)
get() { printf '%s\n' "$ENV_IN" | sed -n "s/^$1=//p" | head -n 1; }

for k in NEXTAUTH_SECRET SALT ENCRYPTION_KEY DATABASE_URL CLICKHOUSE_USER CLICKHOUSE_PASSWORD \
  LANGFUSE_S3_EVENT_UPLOAD_BUCKET LANGFUSE_S3_EVENT_UPLOAD_ENDPOINT \
  LANGFUSE_S3_EVENT_UPLOAD_ACCESS_KEY_ID LANGFUSE_S3_EVENT_UPLOAD_SECRET_ACCESS_KEY; do
  [[ -n $(get "$k") ]] || { echo "a variável $k não veio na entrada; nada foi criado" >&2; exit 1; }
done
[[ $(get ENCRYPTION_KEY) =~ ^[0-9a-fA-F]{64}$ ]] || { echo "ENCRYPTION_KEY não tem 64 caracteres hexadecimais; nada foi criado" >&2; exit 1; }

# postgres://usuario:senha@host-interno:porta/banco?opções -> mesmo acesso, pelo proxy público e com TLS
SRC_DB=$(get DATABASE_URL)
[[ $SRC_DB =~ ^postgres(ql)?://([^@/]+)@[^/]+/([^?]+)(\?(.*))?$ ]] || { echo "DATABASE_URL em formato inesperado; nada foi criado" >&2; exit 1; }
SRC_CREDS=${BASH_REMATCH[2]} SRC_NAME=${BASH_REMATCH[3]} SRC_OPTS=${BASH_REMATCH[5]:-}
if [[ $SRC_OPTS =~ schema=([^&]+) && ${BASH_REMATCH[1]} != public ]]; then
  echo "o Langfuse do Railway usa um schema diferente de public; a migração não cobre esse caso. Nada foi criado" >&2
  exit 1
fi
CH_DB=$(get CLICKHOUSE_DB)
CH_DB=${CH_DB:-default}
[[ $CH_DB =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] || { echo "CLICKHOUSE_DB inválido; nada foi criado" >&2; exit 1; }

SECRETS=(langfuse-app langfuse-clickhouse langfuse-redis langfuse-source)
$KUBECTL create namespace "$NS" --dry-run=client -o yaml </dev/null | $KUBECTL apply -f - >/dev/null
EXISTING=$($KUBECTL -n "$NS" get secret "${SECRETS[@]}" --ignore-not-found -o name </dev/null)
if [[ -n $EXISTING ]]; then
  echo "já existem na namespace $NS: ${EXISTING//$'\n'/, }; nada foi alterado" >&2
  exit 1
fi

# Nenhum dos Secrets existia antes (conferido acima): se algo falhar daqui em diante, todos são desta execução.
DONE=no
undo() {
  [[ $DONE == yes ]] && return
  echo "falhou; apagando os Secrets criados nesta execução" >&2
  $KUBECTL -n "$NS" delete secret "${SECRETS[@]}" --ignore-not-found </dev/null >/dev/null || true
}
trap undo EXIT

create() { # create <nome>, com CHAVE=valor na entrada padrão
  $KUBECTL -n "$NS" create secret generic "$1" --from-env-file=/dev/stdin >/dev/null
}

printf '%s\n' "$ENV_IN" |
  grep -E '^(NEXTAUTH_SECRET|SALT|ENCRYPTION_KEY|SMTP_CONNECTION_URL|EMAIL_FROM_ADDRESS|LANGFUSE_S3_[A-Z_]+)=.+' |
  create langfuse-app

# senhas só com letras e números: entram em URLs e no SQL sem precisar de escape
printf 'CLICKHOUSE_USER=langfuse\nCLICKHOUSE_PASSWORD=%s\nCLICKHOUSE_DB=%s\n' "$(openssl rand -hex 24)" "$CH_DB" |
  create langfuse-clickhouse
printf 'REDIS_AUTH=%s\n' "$(openssl rand -hex 24)" | create langfuse-redis
printf 'SOURCE_DATABASE_URL=postgresql://%s@%s/%s?sslmode=require\nSOURCE_CLICKHOUSE_URL=%s\nSOURCE_CLICKHOUSE_USER=%s\nSOURCE_CLICKHOUSE_PASSWORD=%s\n' \
  "$SRC_CREDS" "$SOURCE_PG_HOST" "$SRC_NAME" "$SOURCE_CLICKHOUSE_URL" "$(get CLICKHOUSE_USER)" "$(get CLICKHOUSE_PASSWORD)" |
  create langfuse-source

DONE=yes
echo "Secrets criados na namespace '$NS': ${SECRETS[*]}"
