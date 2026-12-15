# HOWTO: Currency App Microservices

This repository is the **orchestration hub** for a set of Spring Boot / Spring Cloud microservices that convert amounts between currencies. It holds no application code. It contains:

- `docker-compose.yaml`: builds and runs the whole stack with Docker Compose (Spring Cloud setup with Eureka, Zipkin and RabbitMQ)
- `kubernetes.yaml`: deploys the stack to Kubernetes (Kubernetes Services instead of Eureka, OpenTelemetry tracing, autoscaling)
- `otel-collector-config.yaml`: OpenTelemetry Collector configuration used by `docker-compose.yaml`
- `run-docker-compose.sh`: Docker Compose commands for starting the stack and rebuilding one service
- `commands.md`: links to each service repo, plus Docker and Kubernetes command references

The two setups use different branches of the service repos:

| Setup | Branches | Spring Boot | Service discovery | Tracing |
|---|---|---|---|---|
| Docker Compose (section 3) | `currency-exchange-service` and `currency-conversion-service`: `docker-step-01` | 2.6 (Java 8+) | Eureka (`naming-server`) | Spring Cloud Sleuth → RabbitMQ → Zipkin |
| | `api-gateway`: `main` | 3.5 (Java 17) | Eureka | Micrometer Tracing → OpenTelemetry Collector → Zipkin |
| Kubernetes (section 5) | all three: `main` | 3.5 (Java 17) | Kubernetes Services | Micrometer Tracing → OpenTelemetry Collector → Zipkin |

---

## 1. Overview of features

| Feature | Provided by | Port |
|---|---|---|
| Currency exchange rates (stored in an in-memory H2 DB) | `currency-exchange-service` | 8000 |
| Currency conversion (calls the exchange service via RestTemplate or Feign) | `currency-conversion-service` | 8100 |
| Service discovery and registry (Eureka, Docker Compose only) | `naming-server` | 8761 |
| Single entry point, routing, load balancing and URL rewriting (Spring Cloud Gateway) | `api-gateway` | 8765 |
| Distributed tracing UI and storage | Zipkin (`openzipkin/zipkin:2.23`) | 9411 |
| Receives OpenTelemetry (OTLP) spans and forwards them to Zipkin | OpenTelemetry Collector (`otel/opentelemetry-collector-contrib:0.167.0`) | 4317 / 4318 |
| Message broker that carries Sleuth trace data to Zipkin (Docker Compose only) | RabbitMQ (`rabbitmq:3.8.12-management`) | 5672 / 15672 |
| Fault tolerance: Retry, Circuit Breaker, Rate Limiter, Bulkhead (Resilience4j) | `currency-exchange-service` | 8000 |

### Architecture (Docker Compose)

```
                 ┌──────────────┐
  client ──────► │ api-gateway  │ :8765
                 └──────┬───────┘
                        │  lb://  (looked up in Eureka)
          ┌─────────────┴──────────────┐
          ▼                            ▼
┌─────────────────────┐  Feign  ┌─────────────────────┐
│ currency-conversion │ ──────► │ currency-exchange   │
│ :8100               │         │ :8000 (H2 database) │
└─────────────────────┘         └─────────────────────┘
          │  register                  │  register
          └──────────► naming-server ◄─┘  :8761 (Eureka)

 currency-conversion, currency-exchange ──Sleuth spans──► RabbitMQ :5672 ──────┐
 api-gateway ──OTLP──► otel-collector :4318 ───────────────────────────────────┴──► Zipkin :9411
```

The Kubernetes architecture is in section 5.

---

## 2. Prerequisites

- Docker and Docker Compose. Give Docker Desktop at least 4 GB of memory; 6–8 GB is better for the Kubernetes setup (see section 5).
- For the Kubernetes setup: Docker Desktop 4.102 or later with Kubernetes turned on (cluster provisioning method "kind", 1 node), and `kubectl` 1.34 or later
- To run services outside Docker: Maven, and Java 17+ for the `main` branches (Spring Boot 3) or Java 8+ for `docker-step-01` (Spring Boot 2)
- These repositories cloned **next to this one**, because both setups build them from `../<service>`:

```
git/
├── currency-app/                  ← this repo
├── currency-exchange-service/
├── currency-conversion-service/
├── naming-server/
└── api-gateway/
```

```bash
cd ..   # the parent folder of currency-app
for r in currency-exchange-service currency-conversion-service naming-server api-gateway; do
  git clone https://github.com/gaganichake/$r.git
done
```

Each service has a multi-stage `Dockerfile` that runs the Maven build (and the tests) inside Docker, so you don't need Java or Maven installed to build the images.

---

## 3. Running the stack with Docker Compose

Switch `currency-exchange-service` and `currency-conversion-service` to their `docker-step-01` branches first. Their `main` branches have no Eureka client, and are for Kubernetes. `api-gateway` stays on `main`.

From this directory:

```bash
# Start everything. Images are built only if they do not exist yet.
docker-compose up

# Force a rebuild of all images, e.g. after you change code
docker-compose up --build

# Run in the background
docker-compose up -d

# Stop and remove the containers and the network
docker-compose down
```

The app images are tagged `0.0.1-SNAPSHOT`, except `api-gateway` (`0.0.2-SNAPSHOT`, the Spring Boot 3 version).

To rebuild and restart one service after a code change, without stopping the others:

```bash
docker-compose up -d --build --no-deps api-gateway
docker-compose logs -f api-gateway   # watch it start up
```

`run-docker-compose.sh` lists these commands.

> The app services wait until the healthchecks for `naming-server` and `rabbitmq` pass. Registering with Eureka still takes another 30–60 seconds after that. If the gateway returns `503` right after startup, wait a moment and try again.

Each container is limited to 700 MB of memory (RabbitMQ to 300 MB, the Collector to 256 MB).

The conversion service finds the exchange service through the `CURRENCY_EXCHANGE_URL` environment variable (`http://currency-exchange:8000`), which `docker-compose.yaml` sets. Inside a container, `localhost` is the container itself.

**Tracing in Docker Compose** uses two paths that end in the same Zipkin. The Spring Boot 2 services (`docker-step-01`) send Sleuth spans through RabbitMQ. The Spring Boot 3 gateway exports OpenTelemetry spans over OTLP (`MANAGEMENT_OTLP_TRACING_ENDPOINT`) to the `otel-collector` service, configured by `otel-collector-config.yaml`, which forwards them to Zipkin. Sleuth reads only B3 trace headers, while Micrometer sends W3C `traceparent` by default, so `docker-compose.yaml` sets `MANAGEMENT_TRACING_PROPAGATION_TYPE: w3c,b3` on the gateway to send both. That keeps a request in one trace.

---

## 4. Using the services

Seed exchange rates (from `currency-exchange-service/src/main/resources/data.sql`):

| From | To | Multiple |
|---|---|---|
| USD | INR | 75 |
| EUR | INR | 85 |
| AUD | INR | 80 |

The examples use the Docker Compose setup. In the Kubernetes setup, only the gateway (port 8765) and Zipkin (9411) are published: use section 4.2, or `kubectl port-forward` (section 5) to reach a service directly.

### 4.1 Calling the services directly

```bash
# Exchange rate
curl http://localhost:8000/currency-exchange/from/USD/to/INR

# Conversion using RestTemplate
curl http://localhost:8100/currency-conversion/from/USD/to/INR/quantity/10

# Conversion using the Feign client, which load-balances through Eureka
curl http://localhost:8100/currency-conversion-feign/from/USD/to/INR/quantity/10
```

Each response includes an `environment` field that shows which instance and port served the request. Use it to check that load balancing works.

### 4.2 Calling through the API Gateway (recommended)

The gateway on port **8765** forwards to each service. With Docker Compose it looks the service up in Eureka (`lb://...`); with Kubernetes it calls the Kubernetes Service URL (section 5). The routes are the same:

| Gateway path | Routed to |
|---|---|
| `/currency-exchange/**` | `currency-exchange` |
| `/currency-conversion/**` | `currency-conversion` |
| `/currency-conversion-proxy/**` | rewritten to `/currency-conversion-feign/**` on `currency-conversion` (the Feign version) |
| `/get` | `http://httpbin.org` (demo) |

```bash
curl http://localhost:8765/currency-exchange/from/EUR/to/INR
curl http://localhost:8765/currency-conversion/from/USD/to/INR/quantity/10
curl http://localhost:8765/currency-conversion-proxy/from/AUD/to/INR/quantity/25
```

### 4.3 Resilience4j demo endpoints (currency-exchange)

| Endpoint | Pattern | Behavior |
|---|---|---|
| `/sample-api-demo-retry` | Retry | Up to 5 attempts with exponential backoff (3 s base), then a fallback |
| `/sample-api-demo-circuit-breaker` | Circuit Breaker | Opens at a 50% failure rate and returns the fallback |
| `/sample-api-demo-rate-limiter` | Rate Limiter | 2 calls per 10 s |
| `/sample-api-demo-bulk-head` | Bulkhead | At most 5 concurrent calls |

```bash
curl http://localhost:8000/sample-api-demo-retry
# Watch the circuit breaker open:
watch -n 0.1 curl -s http://localhost:8000/sample-api-demo-circuit-breaker
```

### 4.4 Dashboards and consoles

| UI | URL | Notes |
|---|---|---|
| Eureka dashboard | http://localhost:8761 | Lists the registered service instances (Docker Compose) |
| Zipkin | http://localhost:9411/zipkin/ | Search traces by service name (both setups) |
| RabbitMQ management | http://localhost:15672 | Login `guest` / `guest` (Docker Compose) |
| H2 console | http://localhost:8000/h2-console | JDBC URL `jdbc:h2:mem:testdb` |

---

## 5. Deploying to Kubernetes

`kubernetes.yaml` is the Kubernetes counterpart of `docker-compose.yaml`: one file that deploys the whole stack. It is tested on Docker Desktop 4.102's Kubernetes (1.35.8, one node). It needs Kubernetes 1.23 or later, because the autoscalers use the `autoscaling/v2` API.

```
client ──► api-gateway :8765 ──► currency-conversion :8100 ──► currency-exchange :8000
                 └───────────────────────────────────────────► currency-exchange :8000

all three ──OTLP/HTTP :4318──► otel-collector ──► zipkin :9411
```

| Part | Kubernetes objects | Reachable at |
|---|---|---|
| `currency-exchange` | Deployment, `ClusterIP` Service, HorizontalPodAutoscaler | inside the cluster: `http://currency-exchange:8000` |
| `currency-conversion` | Deployment, `ClusterIP` Service, ConfigMap, HorizontalPodAutoscaler | inside the cluster: `http://currency-conversion:8100` |
| `api-gateway` | Deployment, `LoadBalancer` Service, ConfigMap | http://localhost:8765 (the single entry point) |
| `otel-collector` | Deployment, `ClusterIP` Service, ConfigMap (its configuration) | inside the cluster: `otel-collector:4318` (OTLP/HTTP), `:4317` (OTLP/gRPC) |
| `zipkin` | Deployment, `LoadBalancer` Service | http://localhost:9411/zipkin/ |
| (shared) | `tracing` ConfigMap, read by all three apps | |

Kubernetes Services do the service discovery and load balancing, so there is **no naming server**. The gateway's ConfigMap points its routes at the Kubernetes Services (`CURRENCY_EXCHANGE_ROUTE_URI`, `CURRENCY_CONVERSION_ROUTE_URI`) instead of `lb://` Eureka lookups, and turns off its Eureka client. Tracing is described below.

**Autoscaling:** `currency-exchange` and `currency-conversion` each have a HorizontalPodAutoscaler that runs 1 to 3 pods and adds pods when average CPU passes 50% of the pod's CPU request (`100m`).

- Their Deployments have no `replicas` field, so `kubectl apply` doesn't override the autoscaler.
- The autoscaler adds pods only if CPU stays high for **3 minutes** (`behavior.scaleUp.stabilizationWindowSeconds: 180`). A starting Spring Boot app uses a lot of CPU for a minute or two; without this window every rollout would scale to 3 pods.
- After load drops, the autoscaler waits about 5 minutes before it removes pods.

**Health checks:** each Java app has startup, readiness and liveness probes on `/actuator/health/...`, with a 3-second timeout (a busy JVM can take longer than the default 1 s to answer).

**Images:** the three app containers use `imagePullPolicy: Always`. Docker Desktop's kind cluster keeps its own copy of an image per tag, so after you rebuild an image with the same tag, `IfNotPresent` would keep running the old one. `Always` makes every pod start fetch the current local image.

### Steps

1. Switch `currency-exchange-service`, `currency-conversion-service` and `api-gateway` to their `main` branches (Spring Boot 3, no Eureka in the two services).
2. Stop the Docker Compose stack, which also uses ports 8765 and 9411: `docker-compose down`.
3. Build the images into the local Docker daemon, which Docker Desktop's Kubernetes uses directly:

   ```bash
   docker build -t currency/currency-exchange-service:0.0.13-SNAPSHOT   ../currency-exchange-service
   docker build -t currency/currency-conversion-service:0.0.13-SNAPSHOT ../currency-conversion-service
   docker build -t currency/api-gateway:0.0.2-SNAPSHOT                  ../api-gateway
   ```

4. Install metrics-server once per cluster, so the autoscaler gets CPU readings. Reinstall it whenever Docker Desktop recreates the cluster (for example after an upgrade or a change to the number of nodes). Docker Desktop needs `--kubelet-insecure-tls`:

   ```bash
   kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
   kubectl patch deployment metrics-server -n kube-system --type=json \
     -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
   ```

5. Deploy, and test through the gateway:

   ```bash
   kubectl apply -f kubernetes.yaml
   kubectl get pods,svc,hpa
   kubectl top pods    # CPU and memory per pod, from metrics-server
   curl http://localhost:8765/currency-exchange/from/EUR/to/INR
   curl http://localhost:8765/currency-conversion/from/USD/to/INR/quantity/10
   curl http://localhost:8765/currency-conversion-proxy/from/AUD/to/INR/quantity/25
   # then open http://localhost:9411/zipkin/ and click "Run Query" to see the traces
   ```

To update after a code change, rebuild the image and run `kubectl rollout restart deployment <name>`. With only 4 GB for Docker, restart one Deployment at a time (`kubectl rollout status deployment <name>` waits for it): during a rollout the old and new pods run side by side. To remove everything, run `kubectl delete -f kubernetes.yaml`.

To reach a service directly, bypassing the gateway: `kubectl port-forward svc/currency-exchange 8000:8000`.

### Spring Boot 3 upgrade (`main` branches)

The three services on `main` run **Spring Boot 3.5.16** (the last 3.x release) on **Java 17**, with **Spring Cloud 2025.0.3**. What changed from Spring Boot 2.6:

| Area | Spring Boot 2.6 | Spring Boot 3.5 |
|---|---|---|
| Java | 8 (`maven:3.6.1-jdk-8-alpine` build image) | 17 (`maven:3.9-eclipse-temurin-17` build image) |
| Spring Cloud | 2021.0.1 | 2025.0.3 |
| Persistence API | `javax.persistence.*` | `jakarta.persistence.*` (`CurrencyExchange` entity) |
| Resilience4j | `resilience4j-spring-boot2` | `resilience4j-spring-boot3` (version managed by Spring Cloud) |
| Gateway starter | `spring-cloud-starter-gateway` | `spring-cloud-starter-gateway-server-webflux` (the new name) |
| Tracing | Spring Cloud Sleuth (`spring-cloud-starter-sleuth`, `spring-cloud-sleuth-zipkin`, `spring-rabbit`) | Micrometer Tracing (`micrometer-tracing-bridge-otel`) and the OpenTelemetry OTLP exporter (`opentelemetry-exporter-otlp`) |
| Sampling property | `spring.sleuth.sampler.probability=1.0` | `management.tracing.sampling.probability=1.0` |
| Where spans go | `spring.zipkin.baseUrl` / RabbitMQ | `management.otlp.tracing.endpoint` (OTLP over HTTP) |
| Image tags | `0.0.12-SNAPSHOT` (services), `0.0.1-SNAPSHOT` (gateway) | `0.0.13-SNAPSHOT` (services), `0.0.2-SNAPSHOT` (gateway) |

Spring Boot 4 is the current major version. Moving to it later is a smaller step than this one (Java 17 and `jakarta.*` are already done).

### Tracing in Kubernetes

The apps create spans with **Micrometer Tracing**, which uses **OpenTelemetry** underneath, and export them over **OTLP** (the OpenTelemetry protocol) to an **OpenTelemetry Collector**. The Collector forwards them to Zipkin.

How it is wired:

- **The `tracing` ConfigMap** sets `MANAGEMENT_OTLP_TRACING_ENDPOINT=http://otel-collector:4318/v1/traces` for all three apps. Each app's `application.properties` has `http://localhost:4318/v1/traces` as the default, for running outside a cluster.
- **The OpenTelemetry Collector** (`otel/opentelemetry-collector-contrib:0.167.0`) receives OTLP on ports 4318 (HTTP) and 4317 (gRPC). Its pipeline, in the `otel-collector` ConfigMap:
  - `memory_limiter`: refuses data before the Collector itself runs out of memory
  - `batch`: sends spans in batches
  - `zipkin` exporter, with a `sending_queue` (up to 5000 batches in memory) and `retry_on_failure` (keeps retrying for up to 5 minutes)
- **Zipkin** (`openzipkin/zipkin:2.23`) stores traces in memory, so they are lost when its pod restarts.
- **Trace propagation between services:** the gateway (Spring Cloud Gateway's built-in observability), the `RestTemplate` bean (`RestTemplateConfiguration`; a `new RestTemplate()` would not be instrumented) and the Feign client (the `feign-micrometer` dependency) pass the trace headers on, so a request is one trace across all services.
- **No health-check spans:** each app has an `ObservationConfiguration` class that skips `/actuator/...` requests. Without it, the Kubernetes probes would add several traces per second and hide the real requests.
- **Logs:** every log line includes `[traceId-spanId]`, so you can find a request's logs from its trace in Zipkin.

A request through the gateway shows up in Zipkin as **one trace across `api-gateway`, `currency-conversion` and `currency-exchange`**, for both `/currency-conversion/...` (RestTemplate) and `/currency-conversion-proxy/...` (Feign).

#### Why the Collector, and what happened to RabbitMQ

Micrometer Tracing has no RabbitMQ sender, so the Sleuth → RabbitMQ → Zipkin path doesn't exist in Spring Boot 3. The Collector now plays RabbitMQ's role, and more:

| RabbitMQ advantage | With the Collector |
|---|---|
| **Buffering** while Zipkin is down | `sending_queue` and `retry_on_failure` hold and resend spans. The queue is in memory, so spans still waiting are lost if the Collector itself restarts. RabbitMQ could keep them in a durable queue. |
| **Decoupling** the apps from Zipkin | The apps only know the Collector. To move to Jaeger, Grafana Tempo or a hosted service, change only the Collector's exporter; the apps stay the same. |
| **Smoothing load spikes** | `batch` and the queue absorb bursts; `memory_limiter` protects the Collector. |

The Collector is **optional**. For the simplest setup, an app can send spans straight to a backend instead.

#### Other tracing options

| Option | How | When to choose it |
|---|---|---|
| **Straight to Zipkin, no Collector** | Replace `opentelemetry-exporter-otlp` with `io.opentelemetry:opentelemetry-exporter-zipkin`, set `MANAGEMENT_ZIPKIN_TRACING_ENDPOINT=http://zipkin:9411/api/v2/spans`, and remove the Collector. | Fewest moving parts, when losing spans while Zipkin is down is acceptable. |
| **Another backend through the Collector** | Change the Collector's exporter, e.g. `otlp` to Jaeger or Grafana Tempo, or a vendor exporter. | You want a different UI or long-term storage. The apps don't change. |
| **Zipkin via RabbitMQ** | Only with Spring Cloud Sleuth (Spring Boot 2), as the `docker-step-01` branches do in Docker Compose. | Not available on Spring Boot 3. |

See `commands.md` for the full Docker CLI and `kubectl` cheat sheet (GKE, rollouts, ConfigMaps, autoscaling).

---

## 6. Troubleshooting

| Symptom | Fix |
|---|---|
| `build context ../xyz not found` | Clone the missing service repo next to `currency-app` (see section 2). |
| Gateway returns `503 Service Unavailable` | The services have not registered with Eureka yet. Wait 30–60 s and check http://localhost:8761. |
| No traces in Zipkin (Docker Compose) | Check that RabbitMQ is healthy (`docker-compose ps`). Zipkin starts only after the RabbitMQ healthcheck passes. For the gateway's spans, check the `otel-collector` container's logs. |
| Containers are killed (`OOMKilled`) | Give Docker more memory, or raise `mem_limit` in `docker-compose.yaml`. |
| Code changes do not show up (Docker Compose) | Rebuild with `docker-compose up --build`. |
| Code changes do not show up (Kubernetes) | Rebuild the image, then `kubectl rollout restart deployment <name>`. If you changed `imagePullPolicy` back to `IfNotPresent`, the node keeps the old image for the same tag: use a new tag or `Always`. |
| Port already in use | Stop the local process that uses 8000, 8100, 8761, 8765, 9411, 5672 or 15672, or change the host side of the port mapping. Docker Compose and Kubernetes both use 8765 and 9411, so run only one setup at a time. |
| Gateway returns `500` for a few seconds after one service restarts (Docker Compose) | The gateway still has the old container's address from Eureka. It refreshes within about 30 s. |
| Pod is stuck in `ErrImageNeverPull` or `ImagePullBackOff` (Kubernetes) | Build the image with the exact tag in `kubernetes.yaml` (section 5, step 3). |
| `kubectl` reports `TLS handshake timeout`, or all pods restart at once (Kubernetes) | Docker Desktop ran out of memory, usually during a rollout when old and new pods run side by side. Give Docker 6–8 GB (Settings → Resources), and restart one Deployment at a time. |
| `kubectl get hpa` shows `<unknown>` as the target (Kubernetes) | Install metrics-server (section 5, step 4), and wait about a minute for the first readings. |
| No traces in Zipkin (Kubernetes) | Check that the `otel-collector` and `zipkin` pods are ready (`kubectl get pods`), that the apps have the endpoint (`kubectl exec deploy/currency-exchange -- env \| grep OTLP`), and the Collector's logs (`kubectl logs deploy/otel-collector`). Spans are sent in batches, so wait a few seconds after a request. |
| Zipkin is full of `/actuator/health/...` traces | The app is missing `ObservationConfiguration` (it skips actuator requests), or the pod still runs an old image (see "Code changes do not show up"). |
| A trace stops at `currency-conversion` | The outgoing call isn't instrumented: the `RestTemplate` must be the Spring bean, and Feign needs the `feign-micrometer` dependency. |
| Test fails at build time with `NoClassDefFoundError: io/github/resilience4j/...` | Mixed Resilience4j versions. Don't set a version on `resilience4j-spring-boot3`; let Spring Cloud manage it. |
| `kubectl apply` reports `no matches for kind "HorizontalPodAutoscaler" in version "autoscaling/v2beta2"` | The cluster is Kubernetes 1.26 or later, where `v2beta2` was removed. Use `apiVersion: autoscaling/v2`, as `kubernetes.yaml` does. |
| All Kubernetes objects disappeared | Docker Desktop recreated the cluster (after an upgrade, a reset, or a change to the number of nodes). Rebuild the images if they are gone, reinstall metrics-server, and run `kubectl apply -f kubernetes.yaml` again. |
| Services in Kubernetes try to reach Eureka | `currency-exchange-service` and `currency-conversion-service` are on `docker-step-01`. Switch them to `main` and rebuild the images. |
