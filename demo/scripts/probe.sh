#!/usr/bin/env bash
set -euo pipefail
# Usage: probe.sh [namespace] [reviews|details]
NS=${1:-default}
SVC=${2:-reviews}
case "$SVC" in
  reviews) PATH_PART=reviews/0 ;;
  details) PATH_PART=details/0 ;;
  *) echo 'Dozwolone: reviews, details' >&2; exit 2 ;;
esac
kubectl -n "$NS" exec demo-client -- curl -sS --max-time 3 -o /dev/null -w 'HTTP %{http_code}\n' "http://$SVC.default.svc.cluster.local:9080/$PATH_PART"
