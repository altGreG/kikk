# Istio Ambient Mesh

### Zarządzanie ruchem, bezpieczeństwem i obserwowalnością mikroserwisów

**Kubernetes · Istio 1.32.1 · Gateway API · Bookinfo · Kiali**

[Bookinfo](http://localhost:8080/productpage) · [Kiali](http://localhost:20001/kiali) · [Repozytorium](https://github.com/altGreG/kikk/tree/demo)

## 1. Czym jest Istio?

Istio to **Service Mesh** – warstwa zarządzająca komunikacją usług bez zmiany kodu aplikacji.

| Wyzwanie | Rozwiązanie |
| --- | --- |
| Ograniczenie ryzyka przy wdrażaniu nowych wersji | Traffic Shifting, Canary |
| Awarie zależności | Retry, timeout, circuit breaking, Fault Injection |
| Bezpieczeństwo komunikacji | mTLS, tożsamość usług, autoryzacja |
| Diagnostyka mikroserwisów | Telemetria, graf zależności, metryki |

**Gdzie:** platformy Kubernetes z wieloma mikroserwisami, progressive delivery, Zero Trust, środowiska wieloklastrowe.

---

## 2. Architektura: Sidecar vs Ambient

```mermaid
flowchart TB
    subgraph SC["Sidecar"]
        direction LR
        subgraph SP1["Pod 1"]
            SA["Aplikacja"] <--> E1["Envoy"]
        end
        subgraph SP2["Pod 2"]
            E2["Envoy"] <--> SB["Aplikacja"]
        end
        E1 <-->|mTLS| E2
    end

    subgraph AM["Ambient – przykład ścieżki L7"]
        direction LR
        AP1["Pod 1<br/>Aplikacja"] <--> Z1["ztunnel<br/>L4"]
        Z1 <-->|HBONE / mTLS| W["Waypoint<br/>Envoy L7"]
        W <-->|HBONE / mTLS| Z2["ztunnel<br/>L4"]
        Z2 <--> AP2["Pod 2<br/>Aplikacja"]
    end
```

| Komponent | Rola |
| --- | --- |
| **istiod** | Control Plane – konfiguracja i tożsamości workloadów |
| **Istio CNI** | Przekierowanie ruchu aplikacji do Ambient |
| **ztunnel** | Proxy L4 na każdym węźle: mTLS, autoryzacja, metryki TCP |
| **Waypoint** | Opcjonalne, współdzielone proxy L7: routing HTTP, polityki L7 i telemetria |
| **Ingress Gateway** | Dostęp do aplikacji spoza mesh |

| Cecha | Sidecar | Ambient |
| --- | --- | --- |
| Proxy | Envoy w każdym podzie | ztunnel na węźle + opcjonalny waypoint |
| Dołączenie istniejących podów bez proxy | Zwykle wymaga restartu | Bez restartu |
| L4 / mTLS | Envoy | ztunnel |
| L7 / HTTP | Envoy | Waypoint |

> W Ambient możemy zacząć od bezpiecznej komunikacji L4 i dodać L7 tylko tam, gdzie jest potrzebne. Nie każdy przepływ przechodzi przez waypoint.

### Aplikacja Bookinfo

`przeglądarka → ingress → productpage`

- `productpage → details`
- `productpage → reviews → ratings` (ratings dla v2 i v3)

Waypoint zarządza ruchem do serwisu `reviews`.

| Wersja | Widok recenzji |
| --- | --- |
| `reviews-v1` | Bez gwiazdek |
| `reviews-v2` | Czarne gwiazdki |
| `reviews-v3` | Czerwone gwiazdki |

---

## 3. istioctl – diagnostyka

`kubectl` zarządza zasobami Kubernetes. `istioctl` pozwala dodatkowo zbadać konfigurację i stan Service Mesh.

```bash
kubectl -n default get pods -l app=reviews
istioctl ztunnel-config workloads
istioctl ztunnel-config services
```

- Pody Bookinfo: **1/1**, bez kontenera proxy.
- `PROTOCOL = HBONE`: workload skonfigurowany do komunikacji przez tunel Istio.
- `WAYPOINT = demo-waypoint` dla serwisu `reviews`.

Dodatkowo: `istioctl analyze -n default` (analiza konfiguracji), `istioctl proxy-status` (synchronizacja proxy), `istioctl ztunnel-config certificates` (certyfikaty).

---

## 4. Canary Deployment i rollback

Kontrolowane udostępnianie nowej wersji poprzez podział ruchu (**Traffic Shifting**).

| Etap | reviews-v1 | reviews-v2 |
| --- | ---: | ---: |
| Stable | 100% | 0% |
| Canary | 80% | 20% |
| Rollback | 100% | 0% |

### Konfiguracja HTTPRoute

```yaml
backendRefs:
  - name: reviews-v1
    port: 9080
    weight: 80
  - name: reviews-v2
    port: 9080
    weight: 20
```

### Live demo

Polecenia demonstracyjne wykonywane są z katalogu `demo/`, po przygotowaniu środowiska. Wyniki pokazane poniżej są oczekiwane po propagacji reguł.

```bash
# Stable
bash scripts/sample.sh 15
```

```bash
# Canary
kubectl apply -f 02-canary/canary.yaml
bash scripts/sample.sh 30
```

Przykładowy wynik 30 żądań: 24 × v1 oraz 6 × v2. Rzeczywista próbka może odbiegać od zadanych wag.

```bash
# Rollback
kubectl apply -f 02-canary/rollback.yaml
bash scripts/sample.sh 15
```

**Efekt:** rollback ruchu bez restartowania podów. Wersja v2 nadal działa.

> W Ambient stosujemy `HTTPRoute`. Klasyczne API Istio używa `VirtualService` + `DestinationRule`. Automatyczny rollback na podstawie metryk wymaga dodatkowego mechanizmu, np. Argo Rollouts.

---

## 5. Fault Injection – testowanie odporności

Czy błąd jednej zależności musi oznaczać awarię całej aplikacji?

```yaml
fault:
  abort:
    httpStatus: 503
    percentage:
      value: 100
```

| Stan | Odpowiedź serwisu reviews |
| --- | --- |
| Przed awarią | HTTP 200 |
| Wstrzyknięty błąd | HTTP 503 |
| Po usunięciu reguły | HTTP 200 |

### Live demo

```bash
bash scripts/probe.sh
kubectl delete -f 02-canary/stable.yaml
kubectl apply -f 03-fault-injection/abort.yaml
bash scripts/probe.sh
```

Sekcja recenzji może być niedostępna, a pozostałe elementy Bookinfo nadal działać.

```bash
kubectl delete -f 03-fault-injection/abort.yaml
kubectl apply -f 02-canary/rollback.yaml
bash scripts/probe.sh
```

> `VirtualService` w Ambient ma status Alpha; nie łączymy go z `HTTPRoute` dla tego samego routingu. Alternatywą jest symulacja niedostępnego backendu (nie natywny Fault Injection).

---

## 6. Bezpieczeństwo – mTLS

**mTLS** zapewnia szyfrowanie połączenia i wzajemne uwierzytelnienie workloadów. Istio automatyzuje wydawanie i rotację certyfikatów.

| Mechanizm | Odpowiedzialność |
| --- | --- |
| mTLS | Szyfrowanie i potwierdzanie tożsamości obu stron |
| PeerAuthentication | Wymuszanie uwierzytelnionych połączeń |

### PeerAuthentication: STRICT

Ambient automatycznie używa mTLS w komunikacji wewnątrz mesh. STRICT wymusza odrzucanie połączeń bez Istio mTLS.

```yaml
selector:
  matchLabels:
    app: details
mtls:
  mode: STRICT
```

| Klient | PERMISSIVE | STRICT |
| --- | --- | --- |
| W mesh, komunikacja mTLS | Dozwolony | Dozwolony |
| Poza mesh, plain HTTP | Dozwolony | Zablokowany |

```bash
bash scripts/probe.sh default details
bash scripts/probe.sh istio-demo-outside details
kubectl apply -f 04-security/strict.yaml
bash scripts/probe.sh default details
bash scripts/probe.sh istio-demo-outside details
```

Oczekiwany efekt: klient w mesh otrzymuje HTTP 200, klient poza mesh traci możliwość bezpośredniego połączenia (`HTTP 000` w curl oznacza brak odpowiedzi, nie kod HTTP).

```bash
kubectl delete -f 04-security/strict.yaml
```

---

## 7. Obserwowalność – Kiali

**[Otwórz Kiali](http://localhost:20001/kiali)**

Traffic Graph → namespace `default` → Last 5m → Display → Security

- Graf zależności i rzeczywisty ruch między mikroserwisami.
- Zaobserwowany mTLS na krawędziach.
- Metryki TCP z warstwy L4; metryki HTTP i błędy z waypointa L7.
- Historia ruchu canary i symulowanych awarii w wybranym oknie czasu.

Kiali wizualizuje stan mesh na podstawie konfiguracji oraz danych telemetrycznych z Prometheusa.

---

## 8. Ekosystem i podsumowanie

| Integracja | Zastosowanie |
| --- | --- |
| Kubernetes + Gateway API | Zarządzanie aplikacjami i routingiem |
| Prometheus + Grafana | Metryki i monitoring |
| Kiali | Topologia i diagnostyka mesh |
| OpenTelemetry + Jaeger / Tempo | Distributed tracing po skonfigurowaniu eksportu |
| Argo CD / Flux | GitOps |
| Argo Rollouts / Flagger | Automatyzacja stopniowych wdrożeń z odpowiednim mechanizmem routingu |

**Istio oddziela logikę biznesową od komunikacji między usługami.**

- Zmiana routingu bez zmian w kodzie aplikacji.
- Bezpieczeństwo oparte na tożsamości.
- Wspólna telemetria i diagnostyka.
- Elastyczne wdrażanie L4 i L7 w Ambient.

**Kompromis:** dodatkowe proxy i control plane to koszt zasobów i utrzymania. Prosta aplikacja nie zawsze potrzebuje mesh.

### Źródła

- [Sidecar or Ambient](https://istio.io/latest/docs/overview/dataplane-modes/)
- [Istio Ambient – architektura](https://istio.io/latest/docs/ambient/overview/)
- [istioctl – diagnostyka](https://istio.io/latest/docs/ops/diagnostic-tools/istioctl/)
- [Traffic Shifting w Ambient](https://istio.io/latest/docs/ambient/getting-started/manage-traffic/)
- [VirtualService i funkcje L7 w Ambient](https://istio.io/latest/docs/ambient/usage/l7-features/)
- [PeerAuthentication](https://istio.io/latest/docs/reference/config/security/peer_authentication/)
- [Kiali – Ambient](https://kiali.io/docs/faq/ambient/)

[Pełna instrukcja uruchomienia i scenariusz demo](README.md)
