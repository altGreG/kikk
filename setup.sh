#!/usr/bin/env bash
set -Eeuo pipefail

# Uruchomienie lokalnego środowiska demonstracyjnego Istio Ambient.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

ISTIO_VERSION=1.32.1
GATEWAY_API_VERSION=1.7.0
CLUSTER_NAME=istio-demo
CONTEXT="kind-${CLUSTER_NAME}"
ISTIOCTL="$ROOT/istio-${ISTIO_VERSION}/bin/istioctl"
BOOKINFO_URL=http://127.0.0.1:8080/productpage
KIALI_URL=http://127.0.0.1:20001/kiali
TIMEOUT=300s

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'Błąd: %s\n' "$*" >&2; exit 1; }
k() { kubectl --context "$CONTEXT" "$@"; }

for cmd in kind kubectl curl sh grep mktemp; do
    command -v "$cmd" >/dev/null 2>&1 || die "Brak polecenia: $cmd"
done

for file in kind-config.yaml bookinfo-app/bookinfo.yaml \
    bookinfo-app/bookinfo-versions.yaml bookinfo-app/bookinfo-gateway.yaml \
    tools/prometheus.yaml tools/kiali.yaml; do
    [[ -f "$file" ]] || die "Nie znaleziono pliku $file"
done

TMP_DIR="$(mktemp -d)"
BOOKINFO_PID=''
KIALI_PID=''
cleanup() {
    local status=$?
    trap - EXIT
    for pid in "$BOOKINFO_PID" "$KIALI_PID"; do
        if [[ -n "$pid" ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
    if [[ "$status" -ne 0 && "$status" -ne 130 && "$status" -ne 143 ]]; then
        for file in "$TMP_DIR"/*.log; do
            [[ -f "$file" ]] && cat "$file" >&2
        done
    fi
    rm -rf -- "$TMP_DIR"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'printf "Błąd w linii %s.\n" "$LINENO" >&2' ERR

log '1/8 Pobieranie Istio'
if [[ ! -x "$ISTIOCTL" ]]; then
    curl -fsSL --retry 3 https://istio.io/downloadIstio -o "$TMP_DIR/download-istio.sh"
    ISTIO_VERSION="$ISTIO_VERSION" sh "$TMP_DIR/download-istio.sh"
fi
[[ -x "$ISTIOCTL" ]] || die "Nie znaleziono istioctl: $ISTIOCTL"

log '2/8 Przygotowanie klastra kind'
clusters="$(kind get clusters)"
if grep -Fxq "$CLUSTER_NAME" <<< "$clusters"; then
    log "Używam istniejącego klastra $CLUSTER_NAME"
    kind export kubeconfig --name "$CLUSTER_NAME"
else
    kind create cluster --name "$CLUSTER_NAME" --config kind-config.yaml --wait "$TIMEOUT"
fi
k wait --for=condition=Ready nodes --all --timeout="$TIMEOUT"

log '3/8 Instalacja Gateway API i Istio Ambient'
k apply --server-side -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/v${GATEWAY_API_VERSION}/experimental-install.yaml"
k wait --for=condition=Established --timeout="$TIMEOUT" \
    crd/gateways.gateway.networking.k8s.io \
    crd/httproutes.gateway.networking.k8s.io \
    crd/gatewayclasses.gateway.networking.k8s.io
"$ISTIOCTL" --context "$CONTEXT" install --set profile=ambient --skip-confirmation
k -n istio-system rollout status deployment/istiod --timeout="$TIMEOUT"
k -n istio-system rollout status daemonset/istio-cni-node --timeout="$TIMEOUT"
k -n istio-system rollout status daemonset/ztunnel --timeout="$TIMEOUT"

log '4/8 Włączenie Ambient i wdrożenie Bookinfo'
k label namespace default istio.io/dataplane-mode=ambient --overwrite
k -n default apply -f bookinfo-app/bookinfo.yaml
k -n default apply -f bookinfo-app/bookinfo-versions.yaml
for deployment in productpage-v1 details-v1 ratings-v1 reviews-v1 reviews-v2 reviews-v3; do
    k -n default rollout status "deployment/$deployment" --timeout="$TIMEOUT"
done

log '5/8 Konfiguracja Ingress Gateway'
k -n default apply -f bookinfo-app/bookinfo-gateway.yaml
k -n default annotate gateway bookinfo-gateway \
    networking.istio.io/service-type=ClusterIP --overwrite
k -n default wait --for=condition=Programmed gateway/bookinfo-gateway --timeout="$TIMEOUT"
k -n default rollout status deployment/bookinfo-gateway-istio --timeout="$TIMEOUT"

log '6/8 Instalacja Prometheusa i Kiali'
k apply -f tools/prometheus.yaml
k apply -f tools/kiali.yaml
k -n istio-system rollout status deployment/prometheus --timeout="$TIMEOUT"
k -n istio-system rollout status deployment/kiali --timeout="$TIMEOUT"

log '7/8 Uruchomienie lokalnych tuneli'
# Używamy kubectl bezpośrednio, aby móc zamknąć oba tunele po Ctrl+C.
kubectl --context "$CONTEXT" -n default port-forward --address 127.0.0.1 \
    svc/bookinfo-gateway-istio 8080:80 >"$TMP_DIR/bookinfo.log" 2>&1 &
BOOKINFO_PID=$!
kubectl --context "$CONTEXT" -n istio-system port-forward --address 127.0.0.1 \
    svc/kiali 20001:20001 >"$TMP_DIR/kiali.log" 2>&1 &
KIALI_PID=$!

wait_for_http() {
    local url="$1" pid="$2" file="$3" attempt
    for ((attempt=1; attempt<=120; attempt++)); do
        kill -0 "$pid" 2>/dev/null || die "Tunel nie działa: $url (sprawdź, czy port nie jest zajęty)"
        if grep -q 'Forwarding from 127.0.0.1:' "$file" && \
            curl --noproxy '*' -fsS --max-time 3 -o /dev/null "$url"; then
            return 0
        fi
        sleep 1
    done
    die "Brak odpowiedzi HTTP: $url"
}
wait_for_http "$BOOKINFO_URL" "$BOOKINFO_PID" "$TMP_DIR/bookinfo.log"
wait_for_http "$KIALI_URL" "$KIALI_PID" "$TMP_DIR/kiali.log"

log '8/8 Generowanie ruchu (100 żądań GET)'
for ((i=1; i<=100; i++)); do
    curl --noproxy '*' -fsS --max-time 10 -o /dev/null "$BOOKINFO_URL"
    sleep 0.3
done

printf '\nŚrodowisko gotowe!\nBookinfo: %s\nKiali:    %s\n\n' \
    'http://localhost:8080/productpage' 'http://localhost:20001/kiali'
printf 'W Kiali otwórz Traffic Graph, wybierz namespace default i włącz Security.\n'
printf 'Pozostaw ten terminal otwarty. Ctrl+C zamyka tunele, ale nie usuwa klastra.\n'

while kill -0 "$BOOKINFO_PID" 2>/dev/null && kill -0 "$KIALI_PID" 2>/dev/null; do
    sleep 1
done
die 'Jeden z tuneli został zatrzymany. Uruchom skrypt ponownie.'
