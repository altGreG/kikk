#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
kubectl delete -f 03-fault-injection/abort.yaml --ignore-not-found
kubectl delete -f 04-security/strict.yaml --ignore-not-found
kubectl delete -f 02-canary/stable.yaml --ignore-not-found
kubectl -n default delete svc demo-unavailable --ignore-not-found
kubectl delete -f 05-kiali/traffic.yaml --ignore-not-found
kubectl -n default label svc reviews istio.io/use-waypoint- || true
kubectl delete -f 01-architecture/waypoint.yaml --ignore-not-found
kubectl delete -f 04-security/clients.yaml --ignore-not-found
# Keep the original default ambient label, Bookinfo, ingress, Prometheus and Kiali.
