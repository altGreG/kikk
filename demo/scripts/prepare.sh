#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Run only against the existing demo cluster from the root README.
command -v istioctl >/dev/null
kubectl config current-context
kubectl -n default get svc productpage reviews reviews-v1 reviews-v2 details ratings
kubectl -n istio-system get deployment istiod kiali prometheus
kubectl -n istio-system rollout status daemonset/ztunnel --timeout=120s
kubectl -n istio-system rollout status daemonset/istio-cni-node --timeout=120s
kubectl get gatewayclass istio-waypoint
for app in productpage-v1 details-v1 ratings-v1 reviews-v1 reviews-v2 reviews-v3; do
  kubectl -n default rollout status deployment/"$app" --timeout=120s
done
kubectl label namespace default istio.io/dataplane-mode=ambient --overwrite
# Remove only the demo's temporary policies; leave the original app in place.
kubectl delete -f 03-fault-injection/abort.yaml --ignore-not-found
kubectl delete -f 04-security/strict.yaml --ignore-not-found
kubectl apply -f 01-architecture/waypoint.yaml
kubectl -n default wait --for=condition=Programmed gateway/demo-waypoint --timeout=120s
kubectl -n default label service reviews istio.io/use-waypoint=demo-waypoint --overwrite
kubectl apply -f 04-security/clients.yaml
kubectl -n default wait --for=condition=Ready pod/demo-client --timeout=120s
kubectl -n istio-demo-outside wait --for=condition=Ready pod/demo-client --timeout=120s
kubectl apply -f 02-canary/stable.yaml
kubectl apply -f 05-kiali/traffic.yaml
kubectl -n default rollout status deployment/demo-traffic --timeout=120s
printf '\nSprawdź, czy po propagacji konfiguracji próbka zawiera wyłącznie reviews-v1:\n'
bash scripts/sample.sh 10
