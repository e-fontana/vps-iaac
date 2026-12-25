# Roda dentro do Job langfuse-migrate-clickhouse (imagem curlimages/curl). Não execute direto: use migrate-data.sh.
# Só fala HTTP com os dois ClickHouse. As credenciais vão em arquivos, não na linha de comando.
set -eu
umask 077
DST_URL=${DST_URL:-http://langfuse-clickhouse:8123}
printf 'X-ClickHouse-User: %s\nX-ClickHouse-Key: %s\n' "$SOURCE_CLICKHOUSE_USER" "$SOURCE_CLICKHOUSE_PASSWORD" > /tmp/src
printf 'X-ClickHouse-User: %s\nX-ClickHouse-Key: %s\n' "$CLICKHOUSE_USER" "$CLICKHOUSE_PASSWORD" > /tmp/dst
q() { # q <src|dst>, SQL na entrada padrão
  case $1 in src) url=$SOURCE_CLICKHOUSE_URL ;; dst) url=$DST_URL ;; esac
  curl -sS --fail-with-body --max-time 120 -H "@/tmp/$1" --data-binary @- -o /tmp/out "$url/" ||
    { echo "erro no ClickHouse ($1): $(head -c 600 /tmp/out 2>/dev/null)" >&2; return 1; }
  cat /tmp/out
}
wait_op() { # wait_op <src|dst> <id>
  while :; do
    st=$(echo "SELECT status FROM system.backups WHERE id = '$2'" | q "$1")
    case $st in
      BACKUP_CREATED | RESTORED) return 0 ;;
      CREATING_BACKUP | RESTORING) sleep 3 ;;
      *) echo "falhou: $st" >&2
         echo "SELECT error FROM system.backups WHERE id = '$2'" | q "$1" | cut -c1-600 >&2
         return 1 ;;
    esac
  done
}

DB=$CLICKHOUSE_DB
TAB=$(printf '\t')
case $LANGFUSE_S3_EVENT_UPLOAD_ACCESS_KEY_ID$LANGFUSE_S3_EVENT_UPLOAD_SECRET_ACCESS_KEY in
  *[\'\\]*) echo "a chave do bucket tem aspas ou barra invertida; não dá para usar no SQL" >&2; exit 1 ;;
esac
S3="S3('${LANGFUSE_S3_EVENT_UPLOAD_ENDPOINT%/}/$LANGFUSE_S3_EVENT_UPLOAD_BUCKET/migracao-vps/$STAMP', '$LANGFUSE_S3_EVENT_UPLOAD_ACCESS_KEY_ID', '$LANGFUSE_S3_EVENT_UPLOAD_SECRET_ACCESS_KEY')"
COUNTS="SELECT name, total_rows FROM system.tables WHERE database = '$DB' AND engine LIKE '%MergeTree' AND name NOT LIKE '.inner%' ORDER BY name FORMAT TSV"

[ "$(echo "SELECT count() FROM system.tables WHERE database = '$DB' AND name IN ('traces', 'observations')" | q src)" = 2 ] ||
  { echo "o banco '$DB' de origem não parece ser o do Langfuse; nada foi alterado" >&2; exit 1; }
N=$(echo "SELECT count() FROM system.tables WHERE database = '$DB'" | q dst)
if [ "$N" != 0 ] && [ "$REPLACE" != yes ]; then
  echo "o ClickHouse de destino já tem $N tabelas; nada foi alterado (use --substituir para refazer)" >&2
  exit 1
fi

echo "backup no Railway -> bucket (migracao-vps/$STAMP)..."
ID=$(echo "BACKUP DATABASE \`$DB\` TO $S3 ASYNC FORMAT TSV" | q src)
ID=${ID%%"$TAB"*}
wait_op src "$ID"
echo "$COUNTS" | q src > /tmp/a

echo "restaurando na VPS..."
[ "$N" = 0 ] || echo "DROP DATABASE \`$DB\` SYNC" | q dst
ID=$(echo "RESTORE DATABASE \`$DB\` FROM $S3 ASYNC FORMAT TSV" | q dst)
ID=${ID%%"$TAB"*}
wait_op dst "$ID"
echo "$COUNTS" | q dst > /tmp/b

cat /tmp/b
if cmp -s /tmp/a /tmp/b; then
  echo "contagens iguais às da origem"
else
  echo "contagens diferentes (esperado só se o Langfuse do Railway ainda estiver no ar). Origem:"
  cat /tmp/a
fi
