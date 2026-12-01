# Service Desk Platform

A distributed Service Desk management system designed, deployed, containerized, and operated as part of the Service Engineering curriculum.

## 📌 Project Overview
The Service Desk Platform allows users to view, create, update, and manage system incidents. Initially built as a multi-tier `systemd` deployment and subsequently migrated to a declarative **8-container Docker Compose architecture**, it ensures high availability, network isolation, automated backups, and end-to-end observability.

---

## 🏗 System Architecture (Full Production & Observability Stack — Docker Compose)

```mermaid
flowchart TD
    Client["Clients & Load Generator<br/>(Browser / REST API / ab)"] -->|"HTTPS :443"| Nginx["servicedesk-nginx<br/>(TLS Termination + /metrics ACL)"]
    Nginx -->|"HTTP :8000 (Docker Network)"| Gunicorn["servicedesk-api<br/>(Gunicorn 3 Workers + Flask)"]
    Gunicorn -->|"TCP :5432"| DB[("servicedesk-db<br/>(PostgreSQL 16-alpine)")]

    NodeExp["servicedesk-node-exporter<br/>(:9100)"]
    Prom["servicedesk-prometheus<br/>(:9090)"]
    AlertMgr["servicedesk-alertmanager<br/>(:9093)"]
    Grafana["servicedesk-grafana<br/>(:3000 via SSH Tunnel)"]
    Slack["Slack Webhook<br/>(#servicedesk-alerts)"]
    Backup["servicedesk-backup<br/>(Daily pg_dump -Fc + SHA-256)"]

    Prom -->|"Scrape /metrics 15s"| NodeExp
    Prom -->|"Scrape /metrics 15s"| Gunicorn
    Grafana -->|"PromQL"| Prom
    Prom -->|"Evaluate Rules"| AlertMgr
    AlertMgr -->|"FIRING / RESOLVED"| Slack
    Backup -.->|"Logical Dump -> ./backups"| DB
```

---

## 🛠 Tech Stack

- **Containerization & Orchestration:** Docker Engine & Docker Compose (`docker-compose.yml`)
- **Operating System:** Linux (Ubuntu)
- **Web Server & Reverse Proxy:** Nginx (`nginx:1.27-alpine`)
- **Application Framework:** Python 3 (Flask + Gunicorn WSGI, 3 workers)
- **Database:** PostgreSQL (`postgres:16-alpine`)
- **Observability & Alerting Stack:** Prometheus (`v2.54.1`), Grafana (`11.2.0`), Node Exporter (`v1.8.2`), Alertmanager (`v0.27.0`), Slack Webhooks
- **Testing & Backup Tooling:** ApacheBench (`ab`), `pg_dump` / `pg_restore` with SHA-256 checksums

---

## 🚀 Quick Start (Docker Compose)

### 1. Prerequisites
- Docker Engine & Docker Compose plugin (`docker compose version`)
- OpenSSL (for generating self-signed TLS certificates)
- `apache2-utils` (optional, required only for running `scripts/load_test.sh`)

### 2. Environment & TLS Setup
1. Copy the environment template and configure credentials:
   ```bash
   cp config/servicedesk.env.example .env
   ```
2. Generate a self-signed TLS certificate for Nginx (if not already present in `config/nginx/certs/`):
   ```bash
   mkdir -p config/nginx/certs
   openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
     -keyout config/nginx/certs/servicedesk.key \
     -out config/nginx/certs/servicedesk.crt \
     -subj "/CN=servicedesk.local"
   ```

### 3. Build & Start All 8 Containers
```bash
docker compose up -d --build
docker compose ps
```

### 4. Accessing Services
- **Web UI & REST API:** `https://127.0.0.1/` (Swagger UI at `https://127.0.0.1/apidocs`, Health probe at `https://127.0.0.1/health`)
- **Internal Monitoring Dashboards (via SSH port forwarding):**
  ```bash
  # Inspect container IPs on the internal Docker network:
  docker inspect -f '{{.Name}} - {{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' \
    servicedesk-grafana servicedesk-prometheus servicedesk-alertmanager

  # Forward local ports to container IPs over SSH:
  ssh -L 3000:<GRAFANA_IP>:3000 -L 9090:<PROMETHEUS_IP>:9090 -L 9093:<ALERTMANAGER_IP>:9093 <user>@<VM_IP>
  ```
  - Grafana: `http://127.0.0.1:3000`
  - Prometheus: `http://127.0.0.1:9090`
  - Alertmanager: `http://127.0.0.1:9093`

### 5. Verification, Load Testing & Disaster Recovery
- **End-to-End Automated Functional & DB Tests:**
  ```bash
  ./scripts/run_tests.sh
  ```
- **Progressive Concurrency Load Test (`c = 5, 20, 50, 100`):**
  ```bash
  ./scripts/load_test.sh
  ```
- **Database Restoration from Backup:**
  ```bash
  ./scripts/restore_db.sh ./backups/servicedesk_<TIMESTAMP>.dump
  ```

---

## 📂 Repository Structure

```text
service-desk-platform/
├── config/
│   ├── alertmanager/alertmanager.yml         # Alertmanager routing & Slack receiver template
│   ├── database/schema.sql                   # PostgreSQL schema & idempotent seed data
│   ├── grafana/                              # Datasource & dashboard provisioning + JSON dashboard
│   ├── nginx/                                # Reverse proxy config (servicedesk.conf) & local TLS certs/
│   ├── prometheus/                           # Scrape config (prometheus.yml) & alert rules (alert_rules.yml)
│   └── servicedesk.env.example               # Environment variables template
├── docker/
│   ├── alertmanager/entrypoint.sh            # Runtime secret substitution for Alertmanager config
│   └── api/Dockerfile                        # Multi-worker Gunicorn/Flask container image
├── docs/
│   ├── evidence/                             # Archived load test, backup/restore & reboot verification logs
│   ├── images/                               # Verification screenshots across all phases
│   ├── operations-report.md                  # Part 2: Observability, alerting, load & DR report
│   ├── runbook-systemd.md                    # Legacy runbook for the infrastructure deployed with systemd
│   ├── runbook.md                            # Operator SOPs & incident response playbooks
│   └── technical-report.md                   # Part 1: Architecture, security hardening & deployment report
├── scripts/
│   ├── load_test.sh                          # ApacheBench 4-tier progressive load test suite
│   ├── restore_db.sh                         # Containerized SHA-256 verified pg_restore script
│   └── run_tests.sh                          # Automated E2E API & PostgreSQL verification suite
├── src/                                      # Flask application source (API Blueprint, Web UI, /health, /metrics)
└── docker-compose.yml                        # Full 8-service stack definition
```

---

## 🚀 Deployment Progress

### Part 1: Design and Deployment
- [x] **Phase 1: VM Preparation & Network Hardening**
  - Updated system dependencies and configured hostname (`servicedesk-vm`).
  - Implemented non-privileged system user (`servicedesk`).
  - Configured firewall (`ufw`) allowing strictly SSH (22), HTTP (80), and HTTPS (443).
- [x] **Phase 2: Database Service & Schema Implementation**
  - Installed and secured PostgreSQL service.
  - Created dedicated application database (servicedesk) and unprivileged DB user.
  - Implemented schema for users, incidents, and comments with strict NOT NULL constraints and timestamp triggers.
- [x] **Phase 3: REST API Implementation**
  - Built modular Flask backend with SQLAlchemy ORM.
  - Implemented CRUD REST API endpoints for /api/users, /api/incidents, and /api/incidents/<id>/comments.
  - Enforced unprivileged PostgreSQL service connection.
- [x] **Phase 4: API Documentation (OpenAPI / Swagger)**
  - Integrated Flasgger library for automated Swagger UI generation.
  - Documented OpenAPI specs for all `/api/users`, `/api/incidents`, and `/api/comments` endpoints at `/apidocs`.
- [x] **Phase 5: Web User Interface**
  - Built a modular web frontend using Flask Blueprints (`src/web/`) and Jinja2 templates.
  - Created dashboard (`index.html`) for incident listing and creation, plus detail views (`detail.html`) for status updates and comment threads.
  - Connected frontend forms to the REST API via asynchronous JavaScript (`fetch` API) and styled with custom CSS.
- [x] **Phase 6: Production Deployment (Gunicorn & Nginx Reverse Proxy)**
  - Configured multi-worker WSGI execution using **Gunicorn** managed by a custom `systemd` service (`servicedesk.service`).
  - Deployed **Nginx** as a reverse proxy on port `80`, forwarding requests to the internal Gunicorn socket (`127.0.0.1:8000`) and serving static files.
- [x] **Phase 7: HTTPS / TLS Certificate Configuration**
  - Generated a 2048-bit RSA self-signed SSL/TLS certificate using OpenSSL.
  - Configured **Nginx** to terminate TLSv1.2/TLSv1.3 traffic on port `443` and enforce permanent HTTP-to-HTTPS redirection (`301`) from port `80`.
- [x] **Phase 8: Systemd Service Management & Lifecycle Control**
  - Standardized the application unit as `servicedesk-api.service` to clearly distinguish the backend WSGI/API service from the Nginx reverse proxy and PostgreSQL database units.
  - Enforced strict service dependencies (`Requires=postgresql.service`, `After=network.target postgresql.service`), production environment variables (`FLASK_ENV=production`), unprivileged execution (`User=uo324701`), and automatic fault recovery (`Restart=on-failure`, `RestartSec=5`).
- [x] **Phase 9: Logging & Diagnostics**
  - Configured dedicated Nginx access and error logs (`/var/log/nginx/servicedesk_access.log`, `/var/log/nginx/servicedesk_error.log`) and enabled structured Gunicorn request/error logging (`--access-logfile -`, `--error-logfile -`) routed to `systemd-journald`.
  - Verified cross-layer log correlation across Nginx, Gunicorn/Flask, `journalctl`, and PostgreSQL (`/var/log/postgresql/`).
- [x] **Phase 10: Security Hardening & Access Control**
  - Enforced network perimeter protection via `UFW` (exposing only ports `22`, `80`, and `443`) while isolating Gunicorn (`127.0.0.1:8000`) and PostgreSQL (`127.0.0.1:5432`) strictly to loopback interfaces.
  - Applied principle of least privilege across OS and database layers (`uo324701` service user, dedicated `servicedesk_user` DB role, `chmod 600` on sensitive files), externalized database credentials and `SECRET_KEY` out of source code into `/etc/servicedesk.env` (`chmod 640`, loaded via `systemd` `EnvironmentFile`), disabled Nginx version disclosure (`server_tokens off`), and verified hardened SSH settings.
- [x] **Phase 11: System Verification & Testing**
  - Created an automated verification suite (`scripts/run_tests.sh`) alongside manual validation covering REST API CRUD and comment workflows, full-stack integration (`Web UI -> REST API -> PostgreSQL`), external port isolation (`5432`, `8000`), and automatic service recovery after a full VM reboot.

### Part 2: Operation & Observability
- [x] **Phase 1: Definition of Indicators**
  - Defined and justified Service Level Indicators (SLIs) across infrastructure (CPU, RAM, disk, load average, network), application service (throughput, HTTP error rate, p50/p95/p99 latency, availability), and database layers (`SELECT 1` availability and latency).
- [x] **Phase 2: System Monitoring (Node Exporter & Prometheus)**
  - Deployed `node_exporter` (`127.0.0.1:9100`) and `prometheus` (`127.0.0.1:9090`) as isolated `systemd` services running under dedicated unprivileged system users (`node_exporter`, `prometheus`) with 15-day / 1 GB TSDB retention limits.
- [x] **Phase 3: Application Metrics (/metrics)**
  - Instrumented the Flask/Gunicorn backend (`src/metrics.py`) with `prometheus-client` (`v0.21.1`) using `PROMETHEUS_MULTIPROC_DIR` (`/dev/shm/servicedesk_prom`) to aggregate `servicedesk_http_requests_total` and `servicedesk_http_request_duration_seconds` across all 3 Gunicorn workers, and added `127.0.0.1:8000/metrics` as an active Prometheus scrape target.
- [x] **Phase 4: Health Check (/health)**
  - Implemented `GET /health` (`src/health.py`) executing an active `SELECT 1` probe against PostgreSQL, returning `200 OK` with query latency in milliseconds (`503 Service Unavailable` on DB failure) and exporting `servicedesk_db_up` and `servicedesk_db_health_check_duration_seconds` to `/metrics`.
- [x] **Phase 5: Grafana Dashboard Setup**
  - Deployed `grafana-server` restricted to `127.0.0.1:3000` (accessed via SSH tunnel), provisioned the Prometheus datasource and the 9-panel `Service Desk Platform - Operations Overview` dashboard (`config/grafana/`) covering system, application, and PostgreSQL health metrics.
- [x] **Phase 6: Alert Threshold Definition**
  - Defined and justified `Warning` and `Critical` alerting thresholds in `docs/operations-report.md` calibrated to the VM's 2 vCPU / 1.6 GiB RAM profile, covering service availability, PostgreSQL probe health, `5xx`/`4xx` error rates, `p95` latency, CPU, RAM, and disk saturation.
- [x] **Phase 7: Prometheus Alert Rules & Alertmanager**
  - Deployed `alertmanager` (`v0.27.0`) as a `systemd` service bound to `127.0.0.1:9093`, implemented 13 `Warning`/`Critical` alerting rules (`config/prometheus/alert_rules.yml`), configured severity-based routing (`config/alertmanager/alertmanager.yml`), and verified rule evaluation in Prometheus.
- [x] **Phase 8: Slack Webhook Integration & End-to-End Alerting Verification**
  - Integrated Alertmanager with Slack Incoming Webhooks (`#servicedesk-alerts`) via `systemd` `RuntimeDirectory` + `envsubst` secret injection, decoupled `servicedesk-api` from `postgresql` (`Wants=`), and verified the full `FIRING -> RESOLVED` alerting lifecycle via controlled PostgreSQL fault injection.
- [x] **Phase 9: Load Generation & Testing**
  - Implemented `scripts/load_test.sh` using ApacheBench (`ab`) across four progressive concurrency tiers (`c = 5, 20, 50, 100`; 11,500 total requests), archived raw results in `docs/evidence/load_test_results.txt`, and correlated traffic spikes with Grafana telemetry.
- [x] **Phase 10: Performance Analysis & Saturation Point**
  - Identified the system saturation threshold (`c ≈ 20`, ~600 req/s), quantified TCP queueing latency growth (`p50` scaling from 31 ms to 154 ms under saturation), and confirmed zero HTTP errors across all load tiers.
- [x] **Phase 11: Automated Database Backups**
  - Implemented `scripts/backup_db.sh` (`pg_dump -Fc`, `pg_restore --list` integrity validation, SHA-256 checksums, 7-day retention) automated daily via `servicedesk-backup.timer`.
- [x] **Phase 12: Business Continuity & Controlled Disaster Recovery**
  - Implemented `scripts/restore_db.sh` and verified end-to-end recovery after simulating complete database deletion (`DROP DATABASE WITH (FORCE)`), confirming full restoration of canary records.
- [x] **Phase 13: RPO & RTO Measurement**
  - Established `RPO = 24 hours` and `RTO = 15 minutes`, measuring an actual automated recovery time of **2.62 seconds (`2,621 ms`)**.
- [x] **Phase 14: Controlled Incident Simulations**
  - Simulated and resolved four production incidents (`ServiceDeskAPIDown`, `ServiceDeskPostgreSQLDown`, `HighHostCPUUsageCritical`, and `HighRootDiskUsageCritical`), validating end-to-end detection, Slack alerting (`FIRING` & `RESOLVED`), diagnosis, and recovery.
- [x] **Phase 15: Infrastructure Reboot & Service Auto-Start**
  - Verified automatic startup and full operational readiness of all 8 systemd units (`postgresql`, `servicedesk-api`, `nginx`, `prometheus`, `node_exporter`, `alertmanager`, `grafana-server`, `servicedesk-backup.timer`) following `sudo reboot`.
- [x] **Phase 16: Operations Runbook**
  - Published the initial operator guide and incident response playbooks for the `systemd` deployment in [Legacy Systemd Runbook](docs/runbook-systemd.md) (subsequently superseded by the containerized [Operational Runbook](docs/runbook.md)).

### Part 3: Containerization & Docker Compose Migration
- [x] **Multi-Container Stack Orchestration (`docker-compose.yml`):**
  - Migrated all 8 services (`nginx`, `api`, `db`, `prometheus`, `node-exporter`, `alertmanager`, `grafana`, `db-backup`) into a declarative Docker Compose architecture with internal bridge networking, healthcheck-driven startup ordering (`depends_on: condition: service_healthy`), `restart: unless-stopped` policies, and persistent named volumes (`postgres_data`, `prometheus_data`, `grafana_data, alertmanager_data`).
- [x] **Repository Consolidation & Script Adaptation:**
  - Consolidated service configurations under `config/`, container build/entrypoint definitions under `docker/` (`docker/api/Dockerfile`, `docker/alertmanager/entrypoint.sh`), and adapted `scripts/run_tests.sh` and `scripts/restore_db.sh` for Docker container orchestration with portable SHA-256 checksum verification.

---

## 📖 Documentation & Operational Guides

### Current Architecture (Docker Compose)
- **Operational Runbook (Docker Compose):** Daily container health checklists, safe reload commands, backup/restore procedures, and incident response playbooks in [Operational Runbook](docs/runbook.md).

### Historical Reports (Parts 1 & 2 — Bare-Metal `systemd` Baseline)
- **Part 1 — Design & Deployment:** Initial VM hardening, database schema, REST API, Nginx TLS, and verification logs in [Technical Report](docs/technical-report.md).
- **Part 2 — Operations & Observability:** Monitoring SLIs, Prometheus/Grafana dashboards, alerting rules, load testing, and DR verification in [Operations Report](docs/operations-report.md).
- **Legacy Systemd Runbook:** Archived operator procedures for the pre-containerization `systemd` stack in [Legacy Systemd Runbook](docs/runbook-systemd.md).