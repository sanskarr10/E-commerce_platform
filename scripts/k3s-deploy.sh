#!/usr/bin/env bash
# Build the images locally, import them into k3s and install the Helm chart (single-node demo).
# Needs: docker, k3s (sudo k3s ctr), kubectl, helm. Run from anywhere in the repo.
#
#   scripts/k3s-deploy.sh            build + import + install
#   scripts/k3s-deploy.sh --no-build skip the build/import (images already in k3s)
#   scripts/k3s-deploy.sh --uninstall
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
NAMESPACE=${NAMESPACE:-shop}
REGISTRY=ecommerce-local
TAG=dev
BUILD=1

for arg in "$@"; do
  case "$arg" in
    --no-build) BUILD=0 ;;
    --uninstall)
      helm -n "$NAMESPACE" uninstall shop
      echo "Removed the release. Data volumes and the secret remain: kubectl delete namespace $NAMESPACE"
      exit 0 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

for tool in docker kubectl helm; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }
done

if [ "$BUILD" -eq 1 ]; then
  for svc in user product order payment notification; do
    echo "==> building ${svc}-service"
    docker build -q -t "$REGISTRY/ecommerce-$svc-service:$TAG" "$ROOT/services/$svc-service"
  done
  for app in storefront admin; do
    echo "==> building $app"
    docker build -q --build-arg APP="$app" -t "$REGISTRY/ecommerce-$app:$TAG" "$ROOT/frontend"
  done
  echo "==> importing images into k3s"
  for img in $(docker images --format '{{.Repository}}:{{.Tag}}' | grep "^$REGISTRY/"); do
    docker save "$img" | sudo k3s ctr images import -
  done
fi

"$ROOT/scripts/k8s-secrets.sh" -n "$NAMESPACE"

helm upgrade --install shop "$ROOT/deploy/helm/shop" \
  -n "$NAMESPACE" --create-namespace \
  -f "$ROOT/deploy/helm/shop/values-k3s.yaml" \
  --wait --timeout 10m

echo
echo "Storefront: http://shop.localtest.me   Admin: http://admin.shop.localtest.me"
echo "(*.localtest.me resolves to 127.0.0.1; k3s's Traefik listens on port 80.)"
