#!/usr/bin/env bash
# Génère une CA et un certificat serveur pour le webhook, crée le Secret TLS
# et injecte le caBundle dans la MutatingWebhookConfiguration.
set -euo pipefail
cd "$(dirname "$0")/.."

NS=webhook-system
SVC=theodo-policy-injector
OUT=certs
MANIFEST=manifests/mutating-webhook-config.yaml
while [[ $# -gt 0 ]]; do
  case "$1" in
    --namespace) NS=$2; shift 2 ;;
    --service) SVC=$2; shift 2 ;;
    --out) OUT=$2; shift 2 ;;
    --no-manifest) MANIFEST=""; shift ;;
    *) echo "usage: $0 [--namespace ns] [--service svc]" >&2; exit 2 ;;
  esac
done

mkdir -p "$OUT"
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=theodo-webhook-ca" \
  -keyout "$OUT/ca.key" -out "$OUT/ca.crt" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=$SVC.$NS.svc" \
  -keyout "$OUT/tls.key" -out "$OUT/tls.csr" 2>/dev/null
printf 'subjectAltName=DNS:%s,DNS:%s.%s,DNS:%s.%s.svc,DNS:%s.%s.svc.cluster.local\nextendedKeyUsage=serverAuth\n' \
  "$SVC" "$SVC" "$NS" "$SVC" "$NS" "$SVC" "$NS" > "$OUT/ext.cnf"
openssl x509 -req -in "$OUT/tls.csr" -CA "$OUT/ca.crt" -CAkey "$OUT/ca.key" -CAcreateserial \
  -days 365 -extfile "$OUT/ext.cnf" -out "$OUT/tls.crt" 2>/dev/null
rm -f "$OUT/tls.csr" "$OUT/ext.cnf" "$OUT/ca.srl"

kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n "$NS" create secret tls theodo-policy-injector-tls \
  --cert="$OUT/tls.crt" --key="$OUT/tls.key" --dry-run=client -o yaml | kubectl apply -f -

if [[ -n "$MANIFEST" ]]; then
  CA_B64=$(base64 < "$OUT/ca.crt" | tr -d '\n')
  sed -i.bak -E "s|^([[:space:]]*caBundle:).*|\1 ${CA_B64}|" "$MANIFEST" && rm -f "$MANIFEST.bak"
  echo "caBundle injecté dans $MANIFEST"
fi
echo "Pour inspecter les SAN : openssl x509 -in $OUT/tls.crt -noout -text"
