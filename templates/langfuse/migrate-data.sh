#!/usr/bin/env bash
# Copia os dados do Langfuse do Railway para a VPS, com dois Jobs na namespace "langfuse":
#   langfuse-migrate-postgres    pg_dump do Railway -> Postgres compartilhado (contas, projetos, chaves, prompts)
#   langfuse-migrate-clickhouse  BACKUP no Railway -> bucket do Langfuse -> RESTORE na VPS (traces)
# O Railway só é lido (o ClickHouse de lá grava o backup no bucket, em migracao-vps/).
#
# Uso (no seu computador, com a VPN ligada):
#   KUBECTL="ssh ubuntu@100.95.76.83 sudo k3s kubectl" templates/langfuse/migrate-data.sh [--substituir]
#
#   sem opção      só copia se o destino estiver vazio; senão aborta sem alterar nada
#   --substituir   APAGA os dados do Langfuse NA VPS (nunca no Railway) e copia de novo. Serve para repetir o ensaio.
#
# Pré-requisitos: Secrets criados, ClickHouse no ar e langfuse-web/langfuse-worker com 0 réplicas (o script confere).
# Para a cópia definitiva, pare antes o langfuse e o langfuse-worker no Railway, ou o que chegar depois se perde.
set -euo pipefail

NS=langfuse
KUBECTL=${KUBECTL:-"sudo k3s kubectl"}
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPLACE=no
case ${1:-} in
  "") ;;
  --substituir) REPLACE=yes ;;
  *) echo "uso: migrate-data.sh [--substituir]" >&2; exit 1 ;;
esac

# Um seletor simples por vez: com KUBECTL="ssh ...", o shell da VPS interpretaria os parênteses de "app in (...)".
PODS=$($KUBECTL -n "$NS" get pods -l app=langfuse-web -o name </dev/null)
PODS+=$($KUBECTL -n "$NS" get pods -l app=langfuse-worker -o name </dev/null)
[[ -z $PODS ]] || { echo "langfuse-web/langfuse-worker estão rodando na VPS: deixe os dois com 0 réplicas. Nada foi alterado" >&2; exit 1; }
$KUBECTL -n "$NS" get secret langfuse-app langfuse-db langfuse-clickhouse langfuse-source -o name </dev/null >/dev/null
$KUBECTL -n "$NS" rollout status statefulset/langfuse-clickhouse --timeout=60s </dev/null

run_job() { # run_job <nome> <imagem> <script> <secrets...>
  local name=$1 image=$2 script=$3 s status
  shift 3
  $KUBECTL -n "$NS" delete job "$name" --ignore-not-found --wait=true </dev/null >/dev/null
  {
    cat <<YAML
apiVersion: batch/v1
kind: Job
metadata:
  name: $name
spec:
  backoffLimit: 0
  activeDeadlineSeconds: 3600
  template:
    spec:
      restartPolicy: Never
      automountServiceAccountToken: false
      enableServiceLinks: false
      containers:
        - name: migrate
          image: $image
          resources:
            requests: { cpu: 50m, memory: 64Mi }
            limits: { memory: 512Mi }
          env:
            - { name: REPLACE, value: "$REPLACE" }
            - { name: STAMP, value: "$(date -u +%Y%m%d-%H%M%S)" }
          envFrom:
YAML
    for s in "$@"; do echo "            - secretRef: { name: $s }"; done
    echo '          command: ["sh", "-c"]'
    echo '          args:'
    echo '            - |'
    sed 's/^/              /' "$script"
  } | $KUBECTL -n "$NS" apply -f - >/dev/null

  echo "== $name"
  while :; do
    status=$($KUBECTL -n "$NS" get job "$name" -o 'jsonpath={.status.succeeded}/{.status.failed}' </dev/null)
    [[ $status == / ]] || break
    sleep 5
  done
  $KUBECTL -n "$NS" logs "job/$name" --tail=100 </dev/null || true
  [[ $status == 1/* ]] || { echo "$name falhou (veja o log acima)" >&2; exit 1; }
}

run_job langfuse-migrate-postgres postgres:18-alpine "$HERE/job-postgres.sh" langfuse-source langfuse-db
run_job langfuse-migrate-clickhouse curlimages/curl:8.11.1 "$HERE/job-clickhouse.sh" langfuse-source langfuse-clickhouse langfuse-app
echo "dados copiados. Próximo passo: subir langfuse-web e langfuse-worker com 1 réplica (docs/aplicacoes/langfuse.md)"
