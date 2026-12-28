#!/usr/bin/env bash
# Gera o token de acesso da ai-memory e cria o Secret ai-memory/ai-memory-auth.
# O token é aleatório, nunca é impresso e passa por stdin.
#
# Uso (rode ANTES do push que ativa a ai-memory):
#   ssh ubuntu@<ip-da-vps> 'bash -s' < templates/ai-memory/create-secret.sh
#
# Se o Secret já existir, aborta sem alterar nada. Para trocar o token: apague o Secret, rode de novo, reinicie o
# pod e reconfigure todos os computadores (o token antigo para de valer).
# Desfazer: kubectl -n ai-memory delete secret ai-memory-auth
# Variáveis: KUBECTL (padrão: "sudo k3s kubectl").
set -euo pipefail

KUBECTL=${KUBECTL:-"sudo k3s kubectl"}

if $KUBECTL -n ai-memory get secret ai-memory-auth >/dev/null 2>&1; then
  echo "o Secret ai-memory-auth já existe; nada foi alterado" >&2
  exit 1
fi

token=$(openssl rand -hex 32)
$KUBECTL create namespace ai-memory --dry-run=client -o yaml | $KUBECTL apply -f - >/dev/null
printf 'AI_MEMORY_AUTH_TOKEN=%s\n' "$token" |
  $KUBECTL -n ai-memory create secret generic ai-memory-auth --from-env-file=/dev/stdin >/dev/null

echo "Secret criado: ai-memory/ai-memory-auth"
