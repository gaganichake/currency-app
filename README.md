# HOWTO: Currency App Microservices

This repository is the **orchestration hub** for a set of Spring Boot / Spring Cloud microservices that convert amounts between currencies. It holds no application code. It contains:

- `docker-compose.yaml`: builds and runs the whole stack
- `run-docker-compose.sh`: shortcuts for starting the stack
- `commands.md`: links to each service repo, plus Docker and Kubernetes command references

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
- Java 8+ and Maven, if you want to run services outside Docker
- These repositories cloned **next to this one**, because `docker-compose.yaml` builds them from `../<service>`:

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

Each service directory needs a `Dockerfile`. If the build packages a JAR first, run `mvn clean package` in each service before you build the images.

---

## 3. Running the stack with Docker Compose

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

`run-docker-compose.sh` lists the first two commands.

> Services start in dependency order, but Eureka registration takes 30–60 seconds. If the gateway returns `503` right after startup, wait a moment and try again.

Each container is limited to 700 MB of memory (RabbitMQ to 300 MB). Give Docker at least 4 GB of memory.

---

## 4. Using the services

Seed exchange rates (from `currency-exchange-service/src/main/resources/data.sql`):

| From | To | Multiple |
|---|---|---|
| USD | INR | 75 |
| EUR | INR | 85 |
| AUD | INR | 80 |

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

The gateway on port **8765** resolves each service name through Eureka (`lb://...`):

| Gateway path | Routed to |
|---|---|
| `/currency-exchange/**` | `currency-exchange` |
| `/currency-conversion/**` | `currency-conversion` |
| `/currency-conversion-feign/**` | `currency-conversion` |
| `/currency-conversion-new/**` | rewritten to `/currency-conversion-feign/**` on `currency-conversion` |
| `/get` | `http://httpbin.org` (demo) |

```bash
curl http://localhost:8765/currency-exchange/from/EUR/to/INR
curl http://localhost:8765/currency-conversion/from/USD/to/INR/quantity/10
curl http://localhost:8765/currency-conversion-feign/from/AUD/to/INR/quantity/25
curl http://localhost:8765/currency-conversion-new/from/USD/to/INR/quantity/10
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
| Zipkin | http://localhost:9411/zipkin/ | Search traces by service name |
| RabbitMQ management | http://localhost:15672 | Login `guest` / `guest` |
| H2 console | http://localhost:8000/h2-console | JDBC URL `jdbc:h2:mem:testdb` |

---

## 5. Deploying to Kubernetes

The `commands.md` has a step-by-step command reference for Kubernetes (GKE or a local cluster). In short:

```bash
# Push images to a registry the cluster can reach
docker push <user>/currency-exchange-service:<tag>
docker push <user>/currency-conversion-service:<tag>

# Create the deployments and services
kubectl create deployment currency-exchange   --image=<user>/currency-exchange-service:<tag>
kubectl expose deployment currency-exchange   --type=LoadBalancer --port=8000
kubectl create deployment currency-conversion --image=<user>/currency-conversion-service:<tag>
kubectl expose deployment currency-conversion --type=LoadBalancer --port=8100

# Tell the conversion service where the exchange service is
kubectl create configmap currency-conversion \
  --from-literal=CURRENCY_EXCHANGE_URI=http://currency-exchange

# Scaling, rollouts and autoscaling
kubectl scale deployment currency-exchange --replicas=2
kubectl rollout history deployment currency-exchange
kubectl autoscale deployment currency-exchange --min=1 --max=3 --cpu-percent=5
```

In Kubernetes, the cluster's own service discovery takes the place of Eureka. The Feign client falls back to the `CURRENCY_EXCHANGE_SERVICE_HOST` environment variable that Kubernetes injects.

See `commands.md` for the full Docker CLI cheat sheet, YAML-based deployments, ConfigMaps, rollouts and HPA commands.

---

## 6. Troubleshooting

| Symptom | Fix |
|---|---|
| `build context ../xyz not found` | Clone the missing service repo next to `currency-app` (see section 2). |
| Gateway returns `503 Service Unavailable` | The services have not registered with Eureka yet. Wait 30–60 s and check http://localhost:8761. |
| No traces in Zipkin | Check that RabbitMQ is up. Zipkin uses `restart: always` and retries until RabbitMQ is ready. |
| Containers are killed (`OOMKilled`) | Give Docker more memory, or raise `mem_limit` in `docker-compose.yaml`. |
| Code changes do not show up | Rebuild with `docker-compose up --build`. Repackage the JAR first if the Dockerfile copies a pre-built JAR. |
| Port already in use | Stop the local process that uses 8000, 8100, 8761, 8765, 9411, 5672 or 15672, or change the host side of the port mapping. |
