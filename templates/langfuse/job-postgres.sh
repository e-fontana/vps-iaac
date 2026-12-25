# Roda dentro do Job langfuse-migrate-postgres (imagem postgres:18-alpine). Não execute direto: use migrate-data.sh.
# O Railway usa Postgres 18 e a VPS, 17: o dump é em SQL puro e entra numa transação só (ou tudo, ou nada).
set -eu
umask 077
COUNT="select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind in ('r', 'p')"
dst() { psql -X -q -v ON_ERROR_STOP=1 "$DATABASE_URL" "$@"; }
src() { psql -X -q -v ON_ERROR_STOP=1 "$SOURCE_DATABASE_URL" "$@"; }

[ "$(src -tAc "select to_regclass('public.trace_sessions') is not null and to_regclass('public.prompts') is not null")" = t ] ||
  { echo "o banco de origem não parece ser o do Langfuse; nada foi alterado" >&2; exit 1; }
N=$(dst -tAc "$COUNT")
if [ "$N" != 0 ] && [ "$REPLACE" != yes ]; then
  echo "o banco de destino já tem $N tabelas; nada foi alterado (use --substituir para refazer)" >&2
  exit 1
fi

echo "exportando do Railway..."
pg_dump --schema=public --no-owner --no-privileges --no-comments --file=/tmp/dump.sql "$SOURCE_DATABASE_URL"
# O schema public já existe no destino: ele é recriado aqui, vazio, na mesma transação da carga.
sed -i '/^CREATE SCHEMA public;$/d' /tmp/dump.sql

echo "importando na VPS..."
{
  echo 'SET client_min_messages = warning; DROP SCHEMA public CASCADE; CREATE SCHEMA public;'
  cat /tmp/dump.sql
} > /tmp/load.sql
dst --single-transaction -o /dev/null -f /tmp/load.sql
rm -f /tmp/dump.sql /tmp/load.sql

# Confere tabela por tabela
LIST="select quote_ident(tablename) from pg_tables where schemaname = 'public' order by 1"
T=0 BAD=0 ROWS=0
for t in $(src -tAc "$LIST"); do
  a=$(src -tAc "select count(*) from public.$t")
  b=$(dst -tAc "select count(*) from public.$t")
  T=$((T + 1)) ROWS=$((ROWS + b))
  [ "$a" = "$b" ] || { echo "DIFERENTE: $t origem=$a destino=$b"; BAD=$((BAD + 1)); }
done
echo "$T tabelas, $ROWS linhas no destino, $BAD com contagem diferente"
[ "$BAD" = 0 ] || { echo "diferenças são esperadas só se o Langfuse do Railway ainda estiver no ar" >&2; }
