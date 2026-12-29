# Patient Management System

A Java/Spring Boot microservices platform for managing patient records, billing, authentication, and analytics — built around REST, gRPC, Kafka, and Spring Cloud Gateway.

## Architecture

```mermaid
flowchart TB
    Client(["Client"])
    Gateway["api-gateway<br/>:4004"]
    Auth["auth-service<br/>:4005"]
    Patient["patient-service<br/>:4000"]
    Billing["billing-service<br/>gRPC :9001"]
    Analytics["analytics-service"]
    Kafka[("Kafka<br/>patient topic")]
    AuthDB[("PostgreSQL<br/>auth-service-db")]
    PatientDB[("PostgreSQL / H2")]

    Client -->|HTTP| Gateway
    Gateway -->|"POST /auth/login"| Auth
    Gateway -->|"GET /validate (per request)"| Auth
    Gateway -->|"/api/patients/** (JWT required)"| Patient
    Auth --> AuthDB
    Patient --> PatientDB
    Patient -->|"gRPC: CreateBillingAccount"| Billing
    Patient -->|"publish PatientEvent (protobuf)"| Kafka
    Kafka -->|consume| Analytics
```

Every service is an independent Spring Boot application with its own `pom.xml`, Dockerfile, and (where relevant) its own database. Services talk to each other over REST (via the gateway), gRPC (patient → billing), and Kafka (patient → analytics), never by sharing a database.

## Services

| Service | Responsibility | Port | Persistence | Notes |
|---|---|---|---|---|
| **api-gateway** | Single entry point; routes requests; validates JWTs before forwarding | 4004 | — | Spring Cloud Gateway (WebFlux) |
| **auth-service** | Issues and validates JWTs; owns user credentials | 4005 | PostgreSQL | Spring Security, BCrypt, JJWT |
| **patient-service** | Patient CRUD; publishes patient-created events; requests a billing account per new patient | 4000 | PostgreSQL (falls back to in-memory H2 if unconfigured) | REST + gRPC client + Kafka producer |
| **billing-service** | Creates billing accounts for patients | gRPC: 9001 | — (stub business logic) | gRPC server |
| **analytics-service** | Consumes patient events for downstream analytics | — | — | Kafka consumer |
| **kafka-service** | Kafka broker (KRaft mode, no Zookeeper) | 9092 | — | `docker-compose.yml` only |

## Features implemented

**api-gateway**
- Routes `/api/patients/**` → patient-service, `/auth/login` → auth-service, plus `/api-docs/*` passthroughs for Swagger
- Custom `JwtValidation` gateway filter: calls `auth-service`'s `/validate` endpoint on every protected request and short-circuits with `401` before the request ever reaches a downstream service

**auth-service**
- `POST /login` — authenticates against a `users` table (BCrypt-hashed passwords) and issues a signed JWT (HS256, 10h expiry, carries the user's role as a claim)
- `GET /validate` — validates a bearer token's signature and expiry
- Seeded test user via `data.sql`
- OpenAPI docs via springdoc

**patient-service**
- Full CRUD REST API for patients (`GET/POST/PUT/DELETE /patients`) with request validation and a global exception handler (duplicate email, not-found, validation errors all mapped to clean JSON responses)
- On patient creation: calls `billing-service` over gRPC to create a billing account, and publishes a `PatientEvent` (protobuf) to the `patient` Kafka topic
- OpenAPI docs via springdoc

**billing-service**
- gRPC server implementing `CreateBillingAccount`, built from a shared `.proto` contract with patient-service

**analytics-service**
- Kafka consumer that deserializes protobuf `PatientEvent` messages from the `patient` topic

## Tech stack

- Java 17, Spring Boot 4
- Spring Web(MVC) / Spring WebFlux (gateway), Spring Data JPA, Spring Security, Spring Kafka
- gRPC + Protocol Buffers (`grpc-netty-shaded`, `protobuf-maven-plugin`)
- JJWT for JWT signing/validation
- PostgreSQL, H2 (local fallback)
- Apache Kafka (KRaft mode)
- springdoc-openapi (Swagger UI per service)
- Docker (per-service Dockerfiles)
- Maven (multi-module, independently buildable services)

## Running locally

Each service is independently runnable. There isn't yet a single root `docker-compose.yml` wiring every service and database together, so for now each piece is started individually and wired via environment variable overrides.

### 1. Start Kafka
```bash
docker network create internal   # once
docker compose -f kafka-service/docker-compose.yml up -d
```

### 2. Start Postgres for auth-service
```bash
docker run -d --name auth-service-db \
  -e POSTGRES_DB=db -e POSTGRES_USER=admin_user -e POSTGRES_PASSWORD=password \
  -p 5433:5432 postgres:16.4-alpine
```

### 3. Start the services
```bash
# auth-service (needs Postgres from step 2)
cd auth-service && SPRING_DATASOURCE_URL="jdbc:postgresql://localhost:5433/db" mvn spring-boot:run

# billing-service (no external dependencies)
cd billing-service && mvn spring-boot:run

# patient-service (falls back to in-memory H2 if no datasource is configured)
cd patient-service && mvn spring-boot:run

# api-gateway (point it at the above, running locally rather than via Docker hostnames)
cd api-gateway && AUTH_SERVICE_URL="http://localhost:4005" PATIENT_SERVICE_URL="http://localhost:4000" mvn spring-boot:run
```

### 4. Exercise the flow through the gateway
```bash
# 1. Unauthenticated request is rejected at the gateway
curl -i http://localhost:4004/api/patients
# -> 401

# 2. Log in to get a JWT (seeded test user)
curl -X POST http://localhost:4004/auth/login \
  -H "Content-Type: application/json" \
  -d '{"email":"testuser@test.com","password":"password123"}'

# 3. Call the protected endpoint with the token
curl -i http://localhost:4004/api/patients -H "Authorization: Bearer <token>"
# -> 200 with patient list; patient-service also triggers a gRPC call to
#    billing-service and a Kafka event to analytics-service on creation
```

Ready-made `.http` request files (for curl or the IntelliJ HTTP client) are under `api-requests/`.

## Testing

Each service has its own Maven test suite:
```bash
cd <service> && mvn test
```
`auth-service`'s tests require a reachable Postgres instance (see step 2 above, or override `SPRING_DATASOURCE_URL`).

## Project structure

```
patient-management/
├── api-gateway/        Spring Cloud Gateway + JWT validation filter
├── auth-service/       JWT login/validation, Spring Security, Postgres
├── patient-service/    Patient REST API, gRPC client, Kafka producer
├── billing-service/    gRPC server for billing accounts
├── analytics-service/  Kafka consumer for patient events
├── kafka-service/      Kafka broker docker-compose
└── api-requests/       .http request collections per service
```
