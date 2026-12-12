# Istio Ambient Mesh – Przygotowanie środowiska (Bookinfo, mTLS i Kiali)

Instrukcja uruchomienia Istio w trybie Ambient na Kubernetes, wdrożenia aplikacji Bookinfo oraz obserwacji szyfrowanego ruchu. 

## 1. Wymagania

- Działający klaster Kubernetes (np. kind), z dostępem administracyjnym.
- `kubectl`, `curl` oraz powłoka Bash.
- Istio **1.32.1** i Kubernetes 1.33–1.37
- Dostęp do internetu w celu pobrania manifestów i obrazów.

## 2. Pobranie Istio

```bash
curl -L https://istio.io/downloadIstio | sh -
```
```bash
cd istio-1.32.1
```
```bash
export PATH="$PWD/bin:$PATH"
```

 W nowych terminalach ustaw ponownie `PATH`, jeżeli `istioctl` nie jest dostępny.

## 3. Uruchomienie klastra i instalacja Istio

```bash
kind create cluster --name istio-demo --config kind-config.yaml
```
```bash
istioctl version
```
```bash
istioctl install --set profile=ambient --skip-confirmation
```

| Komponent | Funkcja |
| --- | --- |
| `istiod` | Control plane, konfiguracja i tożsamości workloadów |
| `istio-cni-node` | Przekierowanie ruchu aplikacji do warstwy Ambient |
| `ztunnel` | Proxy L4 na węźle, mTLS i metryki TCP |
| Waypoint | Opcjonalne proxy L7 |

## 4. Ustawienie Kubernetes Gateway API CRDs do konfiguracji rutingu ruchu

```bash
kubectl get crd gateways.gateway.networking.k8s.io &> /dev/null || \
kubectl apply --server-side -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.7.0/experimental-install.yaml

```

## 5. Wdrożenie Bookinfo

```bash
kubectl apply -f ./bookinfo-app/bookinfo.yaml
```
```bash
kubectl apply -f ./bookinfo-app/bookinfo-versions.yaml
```
```bash
kubectl get pods
```

Bookinfo składa się z `productpage`, `details`, `ratings` i trzech wersji `reviews`. Oczekiwany stan to sześć działających podów, każdy `1/1` Ready (przy domyślnej liczbie replik).

```mermaid
flowchart LR
    Browser[Przeglądarka] --> Gateway[bookinfo-gateway]
    Gateway --> Product[productpage]
    Product --> Details[details]
    Product --> Reviews[reviews v1 / v2 / v3]
    Reviews --> Ratings[ratings: v2 i v3]
```

## 6. Ingress Gateway

```bash
kubectl apply -f ./bookinfo-app/bookinfo-gateway.yaml
```
```bash
kubectl annotate gateway bookinfo-gateway networking.istio.io/service-type=ClusterIP --namespace=default
```
```bash
kubectl get gateway
```

W osobnym terminalu uruchom tunel i pozostaw go aktywnego:

```bash
cd istio-1.32.1
```
```bash
export PATH="$PWD/bin:$PATH"
```
```bash
cd ..
```
```bash
kubectl port-forward svc/bookinfo-gateway-istio 8080:80
```

Otwórz <http://localhost:8080/productpage> lub sprawdź odpowiedź:

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/productpage
```

Oczekiwany kod: `200`.

## 7. Bezpieczeństwo – włączenie Ambient i mTLS

Dodaj aplikacje z namespace `default` do mesh:

```bash
kubectl label namespace default istio.io/dataplane-mode=ambient
```

## 8. Wizualizacja – Prometheus i Kiali

Zainstaluj dodatki demonstracyjne z tej samej dystrybucji Istio:

```bash
kubectl apply -f ./tools/prometheus.yaml
```
```bash
kubectl apply -f ./tools/kiali.yaml
```

Uruchom dashboard w osobnym terminalu:

```bash
cd istio-1.32.1
```
```bash
export PATH="$PWD/bin:$PATH"
```
```bash
cd ..
```bash
istioctl dashboard kiali
```

Domyślnie narzędzie otwiera Kiali pod lokalnym adresem <http://localhost:20001/kiali>.

### 9. Generowanie ruchu

Przy nadal aktywnym port-forward Bookinfo wykonaj:

```bash
# generacja ruchu do wyświetlenia w Kialim
for i in $(seq 1 100); do curl -sSI -o /dev/null http://localhost:8080/productpage; done
```

W Kiali:

1. Otwórz **Traffic Graph**.
2. Wybierz namespace `default` i zakres czasu obejmujący wygenerowany ruch.
3. W menu **Display** włącz **Security**.
4. Sprawdź kłódki na połączeniach między workloadami mesh.
5. Wybierz krawędź grafu, aby obejrzeć metryki TCP.

Brak grafu może oznaczać, że Prometheus jeszcze nie zebrał próbek. Wygeneruj ruch ponownie i sprawdź zakres czasu. W tej konfiguracji nie ma waypointa, więc nie należy oczekiwać pełnych metryk HTTP L7 dla ruchu wewnątrz mesh.