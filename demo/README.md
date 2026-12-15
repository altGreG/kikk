# Istio Ambient Mesh

**Cel:** pokazać na istniejącym Bookinfo, że ruchem, bezpieczeństwem i obserwowalnością mikroserwisów można zarządzać bez zmiany kodu aplikacji.

## Przygotowanie przed prezentacją

1. Zainstaluj środowisko zgodnie z głównym [README](../README.md) repozytorium. Upewnij się, że `kubectl` i `istioctl` są w PATH.
2. Przejdz do katalogu `demo/` i wykonuj stamtąd wszystkie poniższe polecenia. 

```bash
cd demo
kubectl config current-context  # oczekiwany: kind-istio-demo
bash scripts/prepare.sh
```

Skrypt dodaje waypoint tylko dla Service `reviews`, dwa pody testowe (jeden poza mesh), routing 100/0 oraz generator ruchu dla Kiali. Nie nadpisuje manifestów Bookinfo. Zakłada czyste środowisko z głównego README, bez innych reguł dla `reviews` i `details`.

Otwórz [Bookinfo](http://localhost:8080/productpage) i [Kiali](http://localhost:20001/kiali). W Kiali wybierz Traffic Graph, namespace `default`, zakres Last 5m, a następnie Display → Security. Upewnij się, że graf zawiera ruch (Prometheus zbiera próbki co 15 s).

**Próba generalna:** wykonaj wcześniej wszystkie etapy, szczególnie Fault Injection i STRICT, następnie przywróć stan początkowy poleceniem `bash scripts/prepare.sh`. Oczekuj wyłącznie `reviews-v1` w próbce początkowej. Jeżeli po `apply` widzisz stary wynik, odczekaj kilka sekund na synchronizację konfiguracji i powtórz próbkę. Nie pokazuj instalacji ani pobierania obrazów na żywo.

> Nie wykonuj `kubectl apply -f 02-canary/`: trzy pliki opisują ten sam obiekt w różnych stanach. Stosuj je pojedynczo, zgodnie ze scenariuszem.

## Scenariusz na żywo

| Czas | Temat | Co widać |
|---|---|---|
| 0:00–1:00 | Po co Istio? | Bookinfo i idea service mesh |
| 1:00–2:30 | Ambient | ztunnel, waypoint, pody 1/1 |
| 2:30–4:30 | Canary + rollback | 100/0 → 80/20 → 100/0 |
| 4:30–6:00 | Fault Injection | HTTP 503 i odzyskanie 200 |
| 6:00–8:00 | mTLS | dostęp z mesh i blokada spoza mesh |
| 8:00–9:30 | Kiali | graf, metryki, kłódki |
| 9:30–10:00 | Podsumowanie | integracje i zastosowanie |

### 1. Po co nam Istio?

**Powiedz:** Kubernetes uruchamia i łączy kontenery, ale nie rozwiązuje automatycznie wszystkich problemów komunikacji między mikroserwisami. Istio to service mesh — wspólna warstwa odpowiedzialna za zarządzanie ruchem, bezpieczeństwo i telemetrię połączeń. Aplikacje nadal mogą używać zwykłego HTTP.

**Pokaż:** stronę Bookinfo. Wersja `reviews-v1` nie ma gwiazdek, `v2` ma czarne, `v3` czerwone. Będziemy sterować tym, która wersja odpowiada, bez modyfikacji Deploymentów.

### 2. Architektura Ambient

```mermaid
flowchart LR
    Browser[Przeglądarka] --> Ingress[Ingress Gateway]
    Ingress --> P[productpage]
    P --> Z1[ztunnel źródłowy]
    Z1 -- mTLS / HBONE --> W[Waypoint: Envoy L7]
    W -- mTLS / HBONE --> Z2[ztunnel docelowy]
    Z2 --> R[reviews v1 / v2 / v3]
    I[istiod: control plane] -. konfiguracja i tożsamość .-> Z1
    I -. konfiguracja .-> W
    I -. konfiguracja i tożsamość .-> Z2
```

To uproszczona ścieżka połączenia `productpage → reviews`. Ztunnele mogą być tym samym proxy, jeśli workloady są na jednym węźle. Nie każde połączenie wymaga waypointa.

| Komponent | Rola |
|---|---|
| `istiod` | Control plane: dystrybucja konfiguracji, certyfikaty i tożsamość workloadów |
| `istio-cni-node` | Przekierowanie ruchu podów do warstwy Ambient |
| `ztunnel` | Proxy L4 na węźle (DaemonSet): mTLS, polityki L4, metryki TCP |
| `waypoint` | Współdzielony Envoy L7: routing HTTP, metryki HTTP i polityki L7 |
| Ingress Gateway | Wejście do aplikacji spoza klastra/mesh |

```bash
kubectl -n istio-system get pods
kubectl -n default get pods -l app=reviews
kubectl -n default get gateway
istioctl ztunnel-config workloads
```

**Powiedz:** W sidecar mode do każdego poda aplikacji dodaje się proxy Envoy (`2/2` w typowym Bookinfo). W Ambient pody aplikacji pozostają `1/1`. Ztunnel obsługuje L4, a waypoint dodajemy tylko tam, gdzie potrzebujemy L7. Nasz waypoint jest osobnym Deploymentem i nie jest ingress gatewayem.

Pokaż manifest `01-architecture/waypoint.yaml` i przypisanie do serwisu:

```bash
kubectl -n default get svc reviews -L istio.io/use-waypoint
```
#### Porównanie Sidecar vs Ambient

Istio oferuje dwa tryby działania Data Plane: Sidecar i Ambient.

| Cecha | Sidecar | Ambient |
|---|---|---|
| Architektura | Proxy Envoy w każdym podzie | Współdzielone proxy |
| Obsługa L4 | Envoy | ztunnel |
| Obsługa L7 | Envoy | Opcjonalny Waypoint |
| Dodanie aplikacji do mesh | Zwykle wymaga restartu poda | Bez restartu istniejących podów bez sidecarów |
| Zużycie zasobów | Dodatkowe proxy w każdym podzie | Współdzielone zasoby proxy |
| mTLS | Tak | Tak |
| Routing HTTP | Envoy | Waypoint |
| Obserwowalność | L4 i L7 | L4, opcjonalnie L7 |
| Dojrzałość | Dłużej rozwijany | Nowsza architektura |

**Powiedz:** W klasycznym Istio każdy pod posiada dodatkowy
kontener Envoy. Ambient rozdziela funkcjonalności na dwie
warstwy: ztunnel obsługuje L4, natomiast Waypoint zapewnia
funkcjonalności L7 tam, gdzie są potrzebne.

Dzięki temu możemy wdrożyć mTLS i podstawowe polityki
bezpieczeństwa bez uruchamiania dodatkowego proxy
w każdym podzie.

**Pokaż:**

kubectl get pods -n default

Pody aplikacji Bookinfo posiadają jeden kontener (1/1),
ponieważ korzystamy z Ambient Mesh.

```mermaid
flowchart TB
    subgraph Sidecar
        direction LR
        subgraph Pod1
            A[Aplikacja]
            E1[Envoy]
            A <--> E1
        end
        subgraph Pod2
            B[Aplikacja]
            E2[Envoy]
            E2 <--> B
        end
        E1 <-->|mTLS| E2
    end

    subgraph Ambient
        direction LR
        C[Aplikacja] <--> Z1[ztunnel]
        Z1 <-->|mTLS| W[Waypoint L7 - opcjonalny]
        W <-->|mTLS| Z2[ztunnel]
        Z2 <--> D[Aplikacja]
    end
```

#### 2.1. Istioctl – diagnostyka Service Mesh

**Powiedz:** `kubectl` pozwala nam zarządzać zasobami Kubernetes,
natomiast `istioctl` umożliwia zajrzenie do wewnętrznej konfiguracji
Istio i diagnozowanie problemów z komunikacją.

**Sprawdzenie wersji Istio:**

```bash
istioctl version
```

Wyświetla wersję klienta, control plane i komponentów data plane.

**Sprawdzenie workloadów w Ambient Mesh:**

```bash
istioctl ztunnel-config workloads
```

Zwróć uwagę na kolumnę `PROTOCOL`. Protokół `HBONE` oznacza,
że workload jest skonfigurowany do komunikacji przez tunel Istio
z wykorzystaniem mTLS. Możemy sprawdzić, które workloady
należą do Ambient Mesh.

**Sprawdzenie przypisania waypointa:**

```bash
istioctl ztunnel-config services
```

W kolumnie `WAYPOINT` dla serwisu `reviews` powinien
pojawić się `demo-waypoint`.

**Sprawdzenie poprawności konfiguracji:**

```bash
istioctl analyze -n default
```

Narzędzie analizuje konfigurację i wykrywa potencjalne błędy
oraz nieprawidłowości w konfiguracji Istio.

**Powiedz:** Dzięki istioctl możemy sprawdzić, czy nasze
manifesty są poprawne oraz czy konfiguracja została
przekazana do proxy.

#### Dodatkowe przydatne komendy istioctl

| Komenda | Zastosowanie |
|---|---|
| `istioctl proxy-status` | Stan synchronizacji konfiguracji proxy z istiod |
| `istioctl waypoint list` | Lista waypointów |
| `istioctl ztunnel-config certificates` | Podgląd certyfikatów wykorzystywanych przez ztunnel |
| `istioctl ztunnel-config policies` | Podgląd polityk załadowanych do ztunnel |
| `istioctl dashboard kiali` | Uruchomienie lokalnego dostępu do Kiali |

### 3. Canary Deployment + rollback

**Powiedz:** `reviews-v2` już działa, ale najpierw żaden ruch nie trafia do niego. Istio pozwala stopniowo udostępniać nową wersję niezależnie od liczby replik. Zmienimy wagi `HTTPRoute` przypiętego do Service `reviews`.

```bash
# Stable: 100% v1, 0% v2 (ustawione w przygotowaniu)
bash scripts/sample.sh 15

# Canary: 80% v1, 20% v2
kubectl apply -f 02-canary/canary.yaml
bash scripts/sample.sh 30
```

Przykładowy wynik (nie gwarantowany):

```text
     24 reviews-v1
      6 reviews-v2
```

Pokaż `02-canary/canary.yaml` (`backendRefs` i `weight`). Odśwież Bookinfo kilka razy: czasem pojawią się czarne gwiazdki. Wynik jest losowy, nie musi wynosić dokładnie 80/20. Jeśli zmiana jeszcze nie weszła, ponów próbkę.

```bash
# Rollback: cały ruch wraca do v1
kubectl apply -f 02-canary/rollback.yaml
bash scripts/sample.sh 15
kubectl -n default get pods -l app=reviews
```

**Powiedz:** to rollback ruchu, nie rollback obrazu. Pod `v2` nadal istnieje. Nie trzeba robić `kubectl rollout undo`. W produkcji automatyzację wdrożeń można połączyć np. z Argo Rollouts (z odpowiednią integracją routingu).

### 4. Fault Injection

**Powiedz:** chcemy sprawdzić, czy awaria zależności zepsuje całą aplikację. Istio może sztucznie wstrzyknąć błąd HTTP lub opóźnienie (bez wyłączania poda). Tutaj wymusimy HTTP 503 dla `reviews`.

```bash
bash scripts/probe.sh                       # HTTP 200
kubectl delete -f 02-canary/stable.yaml      # usuwa demo-reviews HTTPRoute
kubectl apply -f 03-fault-injection/abort.yaml
bash scripts/probe.sh                       # oczekiwane HTTP 503
```

Pokaż `fault.abort.httpStatus: 503` i `percentage.value: 100`. Odśwież Bookinfo — sekcja recenzji powinna pokazać błąd, reszta strony nadal może działać. Bezpośredni probe potwierdza 503, nawet jeśli strona Bookinfo sama zwraca 200.

```bash
kubectl delete -f 03-fault-injection/abort.yaml
kubectl apply -f 02-canary/rollback.yaml
bash scripts/probe.sh                       # oczekiwane HTTP 200
```

**Ważne:** w Istio 1.32.1 `VirtualService` w Ambient ma status Alpha; nie łącz go z `HTTPRoute` dla tego samego waypointa/routingu. Gateway API nie ma natywnego odpowiednika `fault.abort` w tym scenariuszu. Właśnie dlatego na czas tej demonstracji usuwamy mesh HTTPRoute; ingress Bookinfo pozostaje bez zmian. Zweryfikuj działanie wcześniej. Nie używamy EnvoyFilter (nie jest wspierany dla waypointów).

<details>
<summary>Plan B — jeżeli podczas próby VirtualService nie wstrzykuje błędu</summary>

Najpierw odczekaj na propagację i sprawdź, czy waypoint rzeczywiście obsługuje `reviews`. Jeśli nadal nie ma 503, zamiast konfiguracji Alpha użyj symulacji niedostępnego backendu:

```bash
kubectl delete -f 03-fault-injection/abort.yaml --ignore-not-found
kubectl apply -f 03-fault-injection/fallback/unavailable.yaml
bash scripts/probe.sh                       # oczekiwane HTTP 503
# Odśwież Bookinfo, pokaż błąd recenzji.
kubectl apply -f 02-canary/rollback.yaml
kubectl -n default delete svc demo-unavailable
bash scripts/probe.sh                       # oczekiwane HTTP 200
```

Tu `HTTPRoute` kieruje do Service bez endpointów. To demonstracja skutków awarii zależności i routingu awaryjnego, **nie natywny filtr Fault Injection**. Powiedz to publiczności. Wybierz wariant na próbie generalnej, nie podczas 10-minutowego wystąpienia.
</details>

### 5. Bezpieczeństwo i mTLS

**Powiedz:** TLS szyfruje połączenie, a mutual TLS dodatkowo uwierzytelnia obie strony. Istio wydaje i rotuje certyfikaty workloadów. Ambient automatycznie używa mTLS w komunikacji między workloadami mesh; nie potrzebujemy HTTPS w kodzie Bookinfo. `STRICT` nie włącza dopiero szyfrowania — wymusza odrzucenie połączeń bez Istio mTLS.

Mamy dwójke identycznych klientów: w `default` (mesh) i `istio-demo-outside` (poza mesh). Testujemy `details`, który nie ma waypointa — to czysta demonstracja L4.

```bash
# Przed wymuszeniem (domyślnie PERMISSIVE): oba powinny dostać 200
bash scripts/probe.sh default details
bash scripts/probe.sh istio-demo-outside details

# Wymuszamy mTLS dla details
kubectl apply -f 04-security/strict.yaml
bash scripts/probe.sh default details            # HTTP 200
bash scripts/probe.sh istio-demo-outside details  # HTTP 000 / reset / timeout
```

`HTTP 000` to raport curl o braku odpowiedzi HTTP, a nie rzeczywisty status HTTP. Oczekiwany niezerowy kod wyjścia ostatniego polecenia. Po propagacji klient spoza mesh nie może połączyć się bezpośrednio z `details`, klient w mesh nadal działa.

Pokaż `PeerAuthentication` (selektor `app: details`, `mode: STRICT`). Istio potrafi dodatkowo ograniczać dostęp według tożsamości przez `AuthorizationPolicy`; mTLS samo w sobie nie jest listą uprawnień. Nie wymusza HTTPS z przeglądarki do ingress — to oddzielny odcinek.

```bash
# Przywróć stan początkowy (opcjonalnie teraz, albo na koniec)
kubectl delete -f 04-security/strict.yaml
```

### 6. Kiali

**Pokaż:** otwarty wcześniej [Kiali](http://localhost:20001/kiali). Traffic Graph → namespace `default` → Last 5m → Display → Security. Wybierz graf typu Versioned App lub Workload, jeśli dostępny.

- Połączenia `demo-traffic → productpage → details/reviews` pokazują realny ruch.
- Kłódki na krawędziach oznaczają zaobserwowany mTLS. Wybierz krawędź, żeby zobaczyć metryki.
- `reviews` ma waypoint, więc można pokazać metryki HTTP: ruch, opóźnienia, błędy. Bez waypointa dla `details` pozostają głównie metryki L4/TCP.
- Po fault injection w oknie czasowym mogą być widoczne błędy HTTP 5xx. Graf historyczny może nadal pokazywać `v2` po rollbacku, ponieważ obejmuje wcześniejszy ruch.

**Powiedz:** Kiali wizualizuje zależności, stan mesh i konfigurację, a dane telemetryczne pobiera z Prometheusa. Nie jest elementem koniecznym do przekazywania ruchu. Przy dłuższym oknie zobaczymy również wcześniejsze etapy demo. W `Istio Config` można znaleźć zastosowany `HTTPRoute` lub `PeerAuthentication` (jeśli nie został usunięty).

Generator ruchu działa od przygotowania (co ok. sekundę). Jeśli potrzeba, sprawdź:

```bash
kubectl -n default logs deploy/demo-traffic --tail=5
```

### 7. Podsumowanie

**Powiedz:** Istio oddziela logikę biznesową od komunikacji między usługami. Dziś zmieniliśmy routing i politykę bezpieczeństwa, wstrzyknęliśmy awarię i obserwowaliśmy ruch bez zmian w kodzie aplikacji.

## Pytania, które mogą paść

| Pytanie | Krótka odpowiedź |
|---|---|
| Gdzie używa się Istio? | W platformach Kubernetes z wieloma mikroserwisami, w środowiskach wymagających zero trust, kontrolowanych wdrożeń i obserwacji komunikacji między zespołami/usługami; również w architekturach wieloklastrowych. |
| Jakie problemy rozwiązuje? | Spójny mTLS i autoryzacja, routing i traffic splitting, timeouty/retry, odporność i testowanie awarii, wspólne metryki i diagnozowanie zależności. Nie naprawia błędów biznesowych aplikacji. |
| Z czym się łączy? | Kubernetes i Gateway API (konfiguracja), Prometheus + Grafana (metryki), Kiali (topologia i mesh), OpenTelemetry + Jaeger/Tempo (tracing po skonfigurowaniu eksportu i propagacji kontekstu), Argo CD/Flux (GitOps), Argo Rollouts (progressive delivery z właściwym providerem routingu). |
| Czy zawsze potrzebujemy Istio? | Nie. W prostej aplikacji koszt operacyjny dodatkowej warstwy może być większy niż korzyści. Ambient pozwala zacząć od L4 i dokładać L7 selektywnie. |
| Czym różni się od Ingress? | Ingress zarządza wejściem do klastra, mesh przede wszystkim komunikacją wewnętrzną. Istio oferuje oba mechanizmy. |

## Sprzątanie i reset

```bash
# Powrót do stanu początkowego demo (bez ponownej instalacji)
bash scripts/prepare.sh

# Usunięcie tylko elementów dodanych przez demo
bash scripts/cleanup.sh
```

Cleanup pozostawia oryginalne Bookinfo, ingress, Ambient namespace, Prometheus i Kiali. Usuwa dodatkowy waypoint, reguły demo, testowe pody i namespace `istio-demo-outside`, który jest przeznaczony wyłącznie dla tej prezentacji. Zatrzymaj port-forward i dashboard przez Ctrl+C.

## Dokumentacja

- [Ambient overview](https://istio.io/latest/docs/ambient/overview/)
- [Waypoint proxies](https://istio.io/latest/docs/ambient/usage/waypoint/)
- [Traffic splitting w Ambient](https://istio.io/latest/docs/ambient/getting-started/manage-traffic/)
- [L7 w Ambient — status VirtualService i ograniczenia](https://istio.io/latest/docs/ambient/usage/l7-features/)
- [Fault injection](https://istio.io/latest/docs/tasks/traffic-management/fault-injection/)
- [PeerAuthentication](https://istio.io/latest/docs/reference/config/security/peer_authentication/)
- [Kiali — Ambient](https://kiali.io/docs/faq/ambient/)
- [Kiali — Security](https://kiali.io/docs/features/security/)