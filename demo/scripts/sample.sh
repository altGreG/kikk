#!/usr/bin/env bash
set -euo pipefail
N=${1:-30}
[[ "$N" =~ ^[1-9][0-9]*$ ]] || { echo 'Podaj dodatnią liczbę żądań.' >&2; exit 2; }
kubectl -n default exec demo-client -- sh -c '
  i=0
  while [ "$i" -lt "$1" ]; do
    body=$(curl -fsS --max-time 3 http://reviews:9080/reviews/0 2>/dev/null) || body=""
    version=$(printf "%s" "$body" | grep -oE "reviews-v[123]" | head -n 1)
    printf "%s\n" "${version:-ERROR/UNKNOWN}"
    i=$((i+1))
  done
' sh "$N" | sort | uniq -c
