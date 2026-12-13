# HOWTO: Currency App Microservices

This repository is the **orchestration hub** for a set of Spring Boot / Spring Cloud microservices that convert amounts between currencies. It holds no application code. It contains:

- `docker-compose.yaml`: builds and runs the whole stack with Docker Compose (Spring Cloud setup with Eureka, Zipkin and RabbitMQ)
- `kubernetes.yaml`: deploys the stack to Kubernetes (Kubernetes Services instead of Eureka, Zipkin tracing, autoscaling)
- `run-docker-compose.sh`: Docker Compose commands for starting the stack and rebuilding one service
- `commands.md`: links to each service repo, plus Docker and Kubernetes command references

The two setups use different branches of the service repos:

| Setup | `currency-exchange-service` / `currency-conversion-service` branch | Service discovery | Tracing |
|---|---|---|---|
| Docker Compose (section 3) | `docker-step-01` | Eureka (`naming-server`) | Zipkin via RabbitMQ |
| Kubernetes (section 5) | `main` | Kubernetes Services | Zipkin via RabbitMQ (optional: over HTTP) |

`api-gateway` uses `main` in both setups.

---

## 1. Overview of features

| Feature | Provided by | Port |
|---|---|---|
| Currency exchange rates (stored in an in-memory H2 DB) | `currency-exchange-service` | 8000 |
| Currency conversion (calls the exchange service via RestTemplate or Feign) | `currency-conversion-service` | 8100 |
| Service discovery and registry (Eureka) | `naming-server` | 8761 |
| Single entry point, routing, load balancing and URL rewriting (Spring Cloud Gateway) | `api-gateway` | 8765 |
| Distributed tracing | Zipkin (`openzipkin/zipkin:2.23`) | 9411 |
| Message broker that carries trace data to Zipkin | RabbitMQ (`rabbitmq:3.8.12-management`) | 5672 / 15672 |
| Fault tolerance: Retry, Circuit Breaker, Rate Limiter, Bulkhead (Resilience4j) | `currency-exchange-service` | 8000 |

### Architecture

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

 All services ──trace spans──► RabbitMQ :5672 ──► Zipkin :9411
```

---

## 2. Prerequisites

- Docker and Docker Compose
- For the Kubernetes setup: Docker Desktop 4.102 or later with Kubernetes turned on (cluster provisioning method "kind", 1 node), and `kubectl` 1.34 or later
- Java 8+ and Maven, if you want to run services outside Docker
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

Each service has a multi-stage `Dockerfile` that runs the Maven build inside Docker, so you don't need to package a JAR first.

---

## 3. Running the stack with Docker Compose

Switch `currency-exchange-service` and `currency-conversion-service` to their `docker-step-01` branches first. Their `main` branches have no Eureka client, and are for Kubernetes.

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

All app images are tagged `0.0.1-SNAPSHOT`.

To rebuild and restart one service after a code change, without stopping the others:

```bash
docker-compose up -d --build --no-deps api-gateway
docker-compose logs -f api-gateway   # watch it start up
```

`run-docker-compose.sh` lists these commands.

> The app services wait until the healthchecks for `naming-server` and `rabbitmq` pass. Registering with Eureka still takes another 30–60 seconds after that. If the gateway returns `503` right after startup, wait a moment and try again.

Each container is limited to 700 MB of memory (RabbitMQ to 300 MB). Give Docker at least 4 GB of memory.

The conversion service finds the exchange service through the `CURRENCY_EXCHANGE_URL` environment variable (`http://currency-exchange:8000`), which `docker-compose.yaml` sets. Inside a container, `localhost` is the container itself.

---

## 4. Using the services

Seed exchange rates (from `currency-exchange-service/src/main/resources/data.sql`):

| From | To | Multiple |
|---|---|---|
| USD | INR | 75 |
| EUR | INR | 85 |
| AUD | INR | 80 |

The examples use the Docker Compose setup. In the Kubernetes setup, only the gateway (port 8765) is published: use section 4.2, or `kubectl port-forward` (section 5) to reach a service directly.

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
| Eureka dashboard | http://localhost:8761 | Lists the registered service instances |
| Zipkin | http://localhost:9411/zipkin/ | Search traces by service name (both setups) |
| RabbitMQ management | http://localhost:15672 | Login `guest` / `guest` |
| H2 console | http://localhost:8000/h2-console | JDBC URL `jdbc:h2:mem:testdb` |

---

## 5. Deploying to Kubernetes

`kubernetes.yaml` is the Kubernetes counterpart of `docker-compose.yaml`: one file that deploys the whole stack. It is tested on Docker Desktop 4.102's Kubernetes (1.35.8, one node). It needs Kubernetes 1.23 or later, because the autoscalers use the `autoscaling/v2` API.

| Part | Kubernetes objects | Reachable at |
|---|---|---|
| `currency-exchange` | Deployment, `ClusterIP` Service, HorizontalPodAutoscaler | inside the cluster: `http://currency-exchange:8000` |
| `currency-conversion` | Deployment, `ClusterIP` Service, ConfigMap, HorizontalPodAutoscaler | inside the cluster: `http://currency-conversion:8100` |
| `api-gateway` | Deployment, `LoadBalancer` Service, ConfigMap | http://localhost:8765 (the single entry point) |
| `zipkin` | Deployment, `LoadBalancer` Service, `tracing` ConfigMap | http://localhost:9411/zipkin/ |
| `rabbitmq` (optional) | Deployment, `ClusterIP` Service | inside the cluster: `rabbitmq:5672`; management UI through `kubectl port-forward svc/rabbitmq 15672:15672` |

Kubernetes Services do the service discovery and load balancing, so there is **no naming server**. The gateway's ConfigMap points its routes at the Kubernetes Services (`CURRENCY_EXCHANGE_ROUTE_URI`, `CURRENCY_CONVERSION_ROUTE_URI`) instead of `lb://` Eureka lookups, and turns off its Eureka client. Tracing is described below.

**Autoscaling:** `currency-exchange` and `currency-conversion` each have a HorizontalPodAutoscaler that runs 1 to 3 pods and adds pods when average CPU passes 50% of the pod's CPU request (`100m`). Their Deployments have no `replicas` field, so `kubectl apply` doesn't override the autoscaler. After load drops, the autoscaler waits about 5 minutes before it removes pods.

### Steps

1. Switch `currency-exchange-service` and `currency-conversion-service` to their `main` branches (no Eureka).
2. Stop the Docker Compose stack, which also uses port 8765: `docker-compose down`.
3. Build the images into the local Docker daemon, which Docker Desktop's Kubernetes uses directly:

   ```bash
   docker build -t currency/currency-exchange-service:0.0.12-SNAPSHOT   ../currency-exchange-service
   docker build -t currency/currency-conversion-service:0.0.12-SNAPSHOT ../currency-conversion-service
   docker build -t currency/api-gateway:0.0.1-SNAPSHOT                  ../api-gateway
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
   # then open http://localhost:9411/zipkin/ and click "Run Query" to see the traces
   curl http://localhost:8765/currency-exchange/from/EUR/to/INR
   curl http://localhost:8765/currency-conversion/from/USD/to/INR/quantity/10
   curl http://localhost:8765/currency-conversion-proxy/from/AUD/to/INR/quantity/25
   ```

To update after a code change, rebuild the image and run `kubectl rollout restart deployment <name>`. To remove everything, run `kubectl delete -f kubernetes.yaml`.

To reach a service directly, bypassing the gateway: `kubectl port-forward svc/currency-exchange 8000:8000`.

### Tracing in Kubernetes

As in Docker Compose, all three apps send trace spans **through RabbitMQ to Zipkin**:

```
client ──► api-gateway ──► currency-conversion ──► currency-exchange
               │                   │                      │
               └──────────── trace spans ─────────────────┴──► rabbitmq :5672 ──► zipkin :9411
```

How it is wired:

- **RabbitMQ** (`rabbitmq:3.8.12-management`, the same image as in Docker Compose) runs as a Deployment and an internal Service named `rabbitmq`. Spans wait in its `zipkin` queue until Zipkin reads them. Its management UI is at http://localhost:15672 (`guest` / `guest`) after `kubectl port-forward svc/rabbitmq 15672:15672`.
- **Zipkin** (`openzipkin/zipkin:2.23`) runs as a Deployment and a `LoadBalancer` Service named `zipkin`. `RABBIT_URI` makes it read from the queue, and an init container makes it wait for RabbitMQ, as `depends_on` does in Docker Compose. Zipkin keeps traces in memory, so they are lost when its pod restarts.
- **The `tracing` ConfigMap** is read by all three apps:

  | Setting | Value | Purpose |
  |---|---|---|
  | `SPRING_ZIPKIN_SENDER_TYPE` | `rabbit` | Send spans through RabbitMQ. Set to `web` to send them straight to Zipkin over HTTP. |
  | `SPRING_RABBITMQ_HOST` | `rabbitmq` | Where the `rabbit` sender connects. |
  | `SPRING_ZIPKIN_BASEURL` | `http://zipkin:9411/` | Where the `web` sender connects. |
  | `MANAGEMENT_HEALTH_RABBIT_ENABLED` | `false` | Keeps RabbitMQ out of `/actuator/health`, so a broker outage can't make Kubernetes restart the apps. |

- **The services** create trace IDs with Spring Cloud Sleuth. They send them with the `spring-cloud-sleuth-zipkin` and `spring-rabbit` dependencies in `pom.xml` (on `main`).
- **The RestTemplate call** in `currency-conversion-service` uses a `RestTemplate` bean (`RestTemplateConfiguration`). Sleuth adds trace headers only to a `RestTemplate` that Spring creates; one made with `new RestTemplate()` would break the trace at the conversion service. The Feign client is traced automatically.

A request through the gateway shows up in Zipkin as **one trace across `api-gateway`, `currency-conversion` and `currency-exchange`**, for both `/currency-conversion/...` (RestTemplate) and `/currency-conversion-proxy/...` (Feign).

#### Why RabbitMQ for tracing

| Advantage | What it means here |
|---|---|
| **Buffering** | If Zipkin is down, restarting or being upgraded, spans wait in the queue instead of being dropped. With the HTTP sender, spans sent while Zipkin is unavailable are lost. |
| **Decoupling** | The apps only need to reach RabbitMQ. Zipkin can move, scale or be replaced without changing the apps. |
| **Smoothing load spikes** | A burst of traffic produces a burst of spans. The queue absorbs it, and Zipkin reads at its own pace instead of being overloaded. |
| **Same setup as Docker Compose** | Both setups send spans the same way, so what you learn in one applies to the other. |

#### RabbitMQ is optional

Zipkin also accepts spans over HTTP, so tracing works without RabbitMQ. To switch:

1. In the `tracing` ConfigMap, set `SPRING_ZIPKIN_SENDER_TYPE: web`.
2. Optionally, remove the `rabbitmq` Deployment and Service, and remove `RABBIT_URI` and the `wait-for-rabbitmq` init container from the `zipkin` Deployment.
3. Run `kubectl apply -f kubernetes.yaml`, then `kubectl rollout restart deployment currency-exchange currency-conversion api-gateway`. Pods only read ConfigMap values when they start.

Without RabbitMQ there is one less component to run, monitor and secure, and spans reach Zipkin slightly sooner. The cost is losing the buffering above. For a local demo either way works; RabbitMQ matters more when Zipkin isn't always available.

#### Other tracing options

| Option | How | When to choose it |
|---|---|---|
| **Zipkin over HTTP** (no RabbitMQ) | See "RabbitMQ is optional" above. | The simplest setup, when losing spans while Zipkin is down is acceptable. |
| **OpenTelemetry** (Micrometer Tracing) | Upgrade the services to Spring Boot 3, replace Sleuth with Micrometer Tracing and an OpenTelemetry exporter, and usually run an OpenTelemetry Collector that forwards to Zipkin, Jaeger or a hosted backend. | The current standard, and vendor-neutral. Sleuth only supports Spring Boot 2, so this is the long-term path, but it is a much bigger change (Boot 3, Java 17, `jakarta.*` packages). |

See `commands.md` for the full Docker CLI and `kubectl` cheat sheet (GKE, rollouts, ConfigMaps, autoscaling).

---

## 6. Troubleshooting

| Symptom | Fix |
|---|---|
| `build context ../xyz not found` | Clone the missing service repo next to `currency-app` (see section 2). |
| Gateway returns `503 Service Unavailable` | The services have not registered with Eureka yet. Wait 30–60 s and check http://localhost:8761. |
| No traces in Zipkin (Docker Compose) | Check that RabbitMQ is healthy (`docker-compose ps`). Zipkin starts only after the RabbitMQ healthcheck passes. |
| Containers are killed (`OOMKilled`) | Give Docker more memory, or raise `mem_limit` in `docker-compose.yaml`. |
| Code changes do not show up | Rebuild with `docker-compose up --build`. Repackage the JAR first if the Dockerfile copies a pre-built JAR. |
| Port already in use | Stop the local process that uses 8000, 8100, 8761, 8765, 9411, 5672 or 15672, or change the host side of the port mapping. Docker Compose and Kubernetes both use 8765, so run only one setup at a time. |
| Gateway returns `500` for a few seconds after one service restarts (Docker Compose) | The gateway still has the old container's address from Eureka. It refreshes within about 30 s. |
| Pod is stuck in `ErrImageNeverPull` or `ImagePullBackOff` (Kubernetes) | Build the image with the exact tag in `kubernetes.yaml` (section 5, step 3). |
| `kubectl get hpa` shows `<unknown>` as the target (Kubernetes) | Install metrics-server (section 5, step 4), and wait about a minute for the first readings. |
| No traces in Zipkin (Kubernetes) | Check that the `rabbitmq` and `zipkin` pods are ready (`kubectl get pods`), and that the apps have the `tracing` settings (`kubectl exec deploy/currency-exchange -- env \| grep -E 'ZIPKIN\|RABBIT'`). After changing the ConfigMap, restart the apps. Spans are sent in batches, so wait a few seconds after a request. |
| `zipkin` pod stays in `Init:0/1` (Kubernetes) | It is waiting for RabbitMQ. Check the `rabbitmq` pod with `kubectl logs deploy/rabbitmq`. |
| `rabbitmq` pod is `OOMKilled` right after it starts (Kubernetes) | Newer container runtimes allow about 1 billion open files, and RabbitMQ 3.8 (Erlang 23) sizes a startup table from that limit. `kubernetes.yaml` sets `ERL_MAX_PORTS=65536` to cap it. Keep that setting, or use RabbitMQ 3.9 or later. |
| `kubectl apply` reports `no matches for kind "HorizontalPodAutoscaler" in version "autoscaling/v2beta2"` | The cluster is Kubernetes 1.26 or later, where `v2beta2` was removed. Use `apiVersion: autoscaling/v2`, as `kubernetes.yaml` does. |
| All Kubernetes objects disappeared | Docker Desktop recreated the cluster (after an upgrade, a reset, or a change to the number of nodes). Rebuild the images if they are gone, reinstall metrics-server, and run `kubectl apply -f kubernetes.yaml` again. |
| Services in Kubernetes try to reach Eureka | `currency-exchange-service` and `currency-conversion-service` are on `docker-step-01`. Switch them to `main` and rebuild the images. |
