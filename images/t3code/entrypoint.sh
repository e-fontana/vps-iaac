#!/bin/sh
# Ponto de entrada do contêiner do T3 Code: copia os CLIs da imagem para o volume antes de iniciar o servidor.
#
# Por quê: o botão de atualizar do T3 Code atualiza o CLI no lugar onde o binário em uso está instalado (ele deduz o
# prefixo do npm pelo caminho do binário, e ignora NPM_CONFIG_PREFIX). Os CLIs instalados na imagem são do root (não
# graváveis), e a atualização falhava com EACCES. Com a cópia em /data/npm-global (PATH na frente), o binário ativo já está
# no volume, que é gravável, e a atualização funciona.
#
# Regra: a cópia só é refeita quando as versões da imagem mudam (arquivo t3code-seed-id, escrito no build). Entre uma
# imagem e outra, as atualizações feitas pela interface permanecem; uma imagem nova volta os CLIs às versões fixadas
# no Dockerfile. Documentação: docs/aplicacoes/t3code.md
set -eu

SRC=/opt/npm-seed
DST="${NPM_CONFIG_PREFIX:-/data/npm-global}"
WANT="$(cat /usr/local/share/t3code-seed-id)"
MARK="$DST/.image-seed"

if [ "$(cat "$MARK" 2>/dev/null || true)" != "$WANT" ]; then
  echo "t3code: copiando os CLIs da imagem para $DST ($WANT)"
  rm -rf "$DST/lib" "$DST/bin"
  mkdir -p "$DST"
  # "/." copia também os arquivos ocultos (node_modules/.package-lock.json) e preserva os links de bin/.
  cp -a "$SRC/." "$DST/"
  echo "$WANT" > "$MARK"
fi

exec "$@"
