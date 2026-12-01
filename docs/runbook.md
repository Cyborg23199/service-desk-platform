# Service Desk Platform — Operational Runbook (Docker Compose)

> **Environment Note:** This runbook covers the current **containerized Docker Compose architecture** (8 services). For the legacy native `systemd` deployment from Parts 1–2, see [Legacy Systemd Runbook](runbook-systemd.md).

**System:** Service Desk Incident Management Platform  
**Environment:** Single-node Linux VM (`Ubuntu 24.04 LTS`, `4 vCPU`, `4 GiB RAM`, `25 GB Disk`) running Docker Engine & Docker Compose  
**Primary Endpoints:**  
- **Application & API (HTTPS):** `https://<VM_IP>/` | Health: `https://<VM_IP>/health` | Swagger: `https://<VM_IP>/apidocs`  
- **Prometheus:** `http://127.0.0.1:9090` (via SSH tunnel to container IP on `backend` network)  
- **Alertmanager:** `http://127.0.0.1:9093` (via SSH tunnel to container IP on `backend` networkl)  
- **Grafana:** `http://127.0.0.1:3000` (via SSH tunnel to container IP on `backend` network)  

---

## 1. Architecture & Service Dependencies

### 1.1 Request & Telemetry Flow
- **Client Traffic:** `Client (HTTPS :443)` -> `servicedesk-nginx` -> `servicedesk-api (Gunicorn :8000)` -> `servicedesk-db (PostgreSQL 16 :5432)`
- **Observability Pipeline:** `servicedesk-prometheus (:9090)` scrapes `/metrics` from `servicedesk-api` (`:8000`), `servicedesk-node-exporter` (`:9100`), and self (`:9090`) every `15s` -> evaluates `config/prometheus/alert_rules.yml` -> routes alerts to `servicedesk-alertmanager (:9093)` -> dispatches Slack webhook notifications (`#servicedesk-alerts`), while `servicedesk-grafana (:3000)` visualizes Prometheus metrics.
- **Backup Pipeline:** `servicedesk-backup` runs a daily loop executing `pg_dump -Fc` with portable SHA-256 verification into `./backups/` (`7-day` retention).

### 1.2 Startup & Runtime Dependencies
- `servicedesk-api` and `servicedesk-backup` depend on `db` passing its `pg_isready` healthcheck (`depends_on: db: condition: service_healthy`).
- `servicedesk-nginx` depends on `api` passing its `/health` check (`depends_on: api: condition: service_healthy`). If `servicedesk-api` is stopped, Nginx returns `HTTP 502 Bad Gateway`; if `servicedesk-db` is stopped, `/health` degrades to `HTTP 503 Service Unavailable`.

---

## 2. Container Inventory & Essential Commands

| Component | Container Name | Internal Port (Host Binding) | Configuration Path | Log Inspection Command |
| :--- | :--- | :--- | :--- | :--- |
| **Reverse Proxy** | `servicedesk-nginx` | `80`, `443` (`0.0.0.0:80/443`, `frontend` networks) | `config/nginx/servicedesk.conf` | `docker logs --tail 50 servicedesk-nginx` |
| **Backend API** | `servicedesk-api` | `8000` (`backend` & `frontend` networks) | `docker/api/Dockerfile`, `.env` | `docker logs --tail 50 servicedesk-api` |
| **Database** | `servicedesk-db` | `5432` (`backend` network) | `config/database/schema.sql`, `postgres_data` | `docker logs --tail 50 servicedesk-db` |
| **Metrics Scraper** | `servicedesk-prometheus` | `9090` (`backend` network) | `config/prometheus/prometheus.yml` | `docker logs --tail 50 servicedesk-prometheus` |
| **Host Exporter** | `servicedesk-node-exporter` | `9100` (`backend` network) | `docker-compose.yml` | `docker logs --tail 50 servicedesk-node-exporter` |
| **Alert Router** | `servicedesk-alertmanager` | `9093` (`backend` & `frontend` networks) | `config/alertmanager/alertmanager.yml` | `docker logs --tail 50 servicedesk-alertmanager` |
| **Dashboards** | `servicedesk-grafana` | `3000` (`backend` network) | `config/grafana/` | `docker logs --tail 50 servicedesk-grafana` |
| **Daily DB Backup** | `servicedesk-backup` | `-` (`backend` network) | `docker-compose.yml`, `./backups/` | `docker logs --tail 50 servicedesk-backup` |

---

## 3. Standard Operating Procedures (SOPs)

### 3.1 Post-Reboot & Daily Health Checklist
Run the following verification commands after maintenance or VM reboot:

```bash
docker compose ps
curl -sk [https://127.0.0.1/health](https://127.0.0.1/health)
docker exec servicedesk-prometheus wget -qO- http://localhost:9090/-/healthy
docker exec servicedesk-grafana wget -qO- http://localhost:3000/api/health
df -h /
```

**Expected Outcome:** All 8 containers report `Up` (with `db` and `api` showing `(healthy)`), `/health` returns `{"status":"healthy"}`, Prometheus and Grafana report healthy states, and `/` disk usage is `< 80%`.

### 3.2 Safe Configuration Reloads & Container Updates
- **Nginx:** `docker exec servicedesk-nginx nginx -t && docker exec servicedesk-nginx nginx -s reload`
- **Prometheus & Alert Rules:** `docker exec servicedesk-prometheus promtool check config /etc/prometheus/prometheus.yml && docker exec servicedesk-prometheus promtool check rules /etc/prometheus/alert_rules.yml && docker compose restart prometheus`
- **Alertmanager:** `docker compose restart alertmanager` (re-renders `/tmp/alertmanager.yml` from `config/alertmanager/alertmanager.yml` with `.env` secrets)
- **Rebuild API Image after Code Changes:** `docker compose up -d --build api`

---

## 4. Incident Response Playbooks (Main Alerts & Recovery)

### 4.1 `ServiceDeskAPIDown` (`CRITICAL`)
- **Trigger:** `up{job="servicedesk_api"} == 0` for `> 1m`. Users see `HTTP 502 Bad Gateway`.
- **Diagnosis:**
  ```bash
  docker compose ps api
  docker logs --tail 40 servicedesk-api
  ```
- **Remediation:**
  ```bash
  docker compose restart api
  curl -sk [https://127.0.0.1/health](https://127.0.0.1/health)
  ```
- **Escalation:** If Gunicorn fails to start repeatedly, verify `.env` variables against `config/servicedesk.env.example` and inspect recent commits (`git log -n 5`).

### 4.2 `ServiceDeskPostgreSQLDown` (`CRITICAL`)
- **Trigger:** `max(servicedesk_db_up) == 0` for `> 1m`. `/health` returns `HTTP 503`; API mutations return `HTTP 500`.
- **Diagnosis:**
  ```bash
  docker compose ps db
  docker logs --tail 40 servicedesk-db
  df -h /
  ```
- **Remediation:**
  ```bash
  docker compose start db
  curl -sk [https://127.0.0.1/health](https://127.0.0.1/health)
  ```
- **Escalation:** If PostgreSQL fails due to corrupted data files or accidental database drop, execute the Disaster Recovery procedure in Section 5.2.

### 4.3 `HighHostCPUUsageWarning` / `HighHostCPUUsageCritical` (`> 75%` / `> 90%`)
- **Trigger:** Sustained host CPU utilization above threshold (`for: 5m` warning / `for: 3m` critical).
- **Diagnosis:**
  ```bash
  uptime
  docker stats --no-stream
  ps -eo pid,ppid,cmd,%cpu,%mem --sort=-%cpu | head -n 10
  ```
- **Remediation:**
  - If caused by legitimate traffic spikes, inspect `HTTP Requests / sec` in Grafana (saturation threshold is `~550–600 RPS`).
  - If caused by a runaway process, terminate it safely (`kill -TERM <PID>`, or `kill -9 <PID>` if unresponsive).

### 4.4 `HighHostMemoryUsageWarning` / `HighHostMemoryUsageCritical` (`> 80%` / `> 92%`)
- **Trigger:** Available RAM drops below `20%` (`warning`) or `8%` (`critical`, high OOM-killer risk).
- **Diagnosis:**
  ```bash
  free -h
  docker stats --no-stream
  ```
- **Remediation:** Restart memory-heavy non-critical containers (`docker compose restart grafana prometheus`) or verify Gunicorn worker count (`--workers 3` in `docker/api/Dockerfile`).

### 4.5 `HighRootDiskUsageWarning` / `HighRootDiskUsageCritical` (`> 80%` / `> 90%`)
- **Trigger:** Root filesystem (`/`) usage exceeds `80%` (`for: 10m`) or `90%` (`for: 5m`).
- **Diagnosis:**
  ```bash
  df -h /
  docker system df
  ```
- **Remediation:**
  - Prune dangling Docker build cache and unused images: `docker system prune -f`
  - Vacuum old host journal logs: `sudo journalctl --vacuum-time=7d`
  - Verify `./backups/` honors the 7-day retention policy.

### 4.6 `HighHTTP5xxErrorRateWarning` / `HighHTTP5xxErrorRateCritical` (`> 1%` / `> 5%`)
- **Trigger:** Elevated server-side errors (`HTTP 5xx`) across API endpoints.
- **Diagnosis:**
  ```bash
  docker logs --tail 50 servicedesk-api
  docker logs --tail 50 servicedesk-nginx
  ```
- **Remediation:** Correlate failing endpoints in Grafana (`HTTP Errors` panel) with database health (`servicedesk_db_up`) and restart `api` (`docker compose restart api`) if worker deadlock is suspected.

---

## 5. Backup & Database Restoration Procedures

- **RPO Target:** `24 hours` (automated daily backup loop in `servicedesk-backup`).
- **RTO Target:** `15 minutes` (validated actual containerized recovery time: **`2.52 seconds`**).

### 5.1 Manual On-Demand Backup (Pre-Maintenance)
```bash
cd ~/service-desk-platform
docker exec servicedesk-backup /bin/sh -c 'FILE=/backups/servicedesk_$(date +\%Y\%m\%d_\%H\%M\%S).dump && pg_dump -Fc -f$FILE && (cd /backups && sha256sum $(basename$FILE) > $(basename$FILE).sha256)'
ls -lh ./backups/
```

### 5.2 Full Database Restoration (`scripts/restore_db.sh`)
```bash
cd ~/service-desk-platform
LATEST_DUMP="$(ls -t ./backups/servicedesk_*.dump | head -n 1)"
./scripts/restore_db.sh "${LATEST_DUMP}"
curl -sk [https://127.0.0.1/health](https://127.0.0.1/health)
```