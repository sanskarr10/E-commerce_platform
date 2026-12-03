#!/usr/bin/env bash
# Create the shared Secret the Helm chart expects (default name: shop-secrets).
# Generates random passwords and a fresh RS256 key pair. Refuses to overwrite an existing Secret
# unless --force is given, because rotating database passwords or the JWT key on a live system
# locks you out of existing data / logs everyone out.
#
#   scripts/k8s-secrets.sh [-n namespace] [--name shop-secrets] [--admin-email you@example.com] [--force]
set -euo pipefail

NAMESPACE=shop
NAME=shop-secrets
ADMIN_EMAIL=admin@shop.dev
FORCE=0

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--namespace) NAMESPACE=$2; shift 2 ;;
    --name) NAME=$2; shift 2 ;;
    --admin-email) ADMIN_EMAIL=$2; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

for tool in kubectl openssl; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }
done

kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$NAMESPACE"

if kubectl -n "$NAMESPACE" get secret "$NAME" >/dev/null 2>&1 && [ "$FORCE" -ne 1 ]; then
  echo "Secret $NAME already exists in $NAMESPACE; leaving it alone (use --force to replace it)."
  exit 0
fi

# URL-safe: these end up inside connection URLs.
rand() { openssl rand -base64 36 | tr -dc 'A-Za-z0-9' | head -c 24; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
chmod 700 "$tmp"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$tmp/jwt_private.pem" 2>/dev/null
openssl rsa -in "$tmp/jwt_private.pem" -pubout -out "$tmp/jwt_public.pem" 2>/dev/null

ADMIN_PASSWORD="$(rand)Aa1"

kubectl -n "$NAMESPACE" create secret generic "$NAME" \
  --from-literal=postgres-user=ecommerce \
  --from-literal=postgres-password="$(rand)" \
  --from-literal=mysql-user=catalog \
  --from-literal=mysql-password="$(rand)" \
  --from-literal=mysql-root-password="$(rand)" \
  --from-literal=rabbitmq-user=ecommerce \
  --from-literal=rabbitmq-password="$(rand)" \
  --from-literal=admin-email="$ADMIN_EMAIL" \
  --from-literal=admin-password="$ADMIN_PASSWORD" \
  --from-file=jwt_private.pem="$tmp/jwt_private.pem" \
  --from-file=jwt_public.pem="$tmp/jwt_public.pem" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Secret $NAME written to namespace $NAMESPACE."
echo "Admin login: $ADMIN_EMAIL / $ADMIN_PASSWORD   (shown once; stored in the Secret)"
