# Service Desk Platform - Technical Report

> **Architecture Note:** This report documents the original bare-metal `systemd` deployment and verification evidence from Parts 1 & 2. The platform has since been migrated to a containerized **Docker Compose** architecture (`docker-compose.yml`). For current setup and operational procedures, see [README.md](../README.md) and the [Operational Runbook (Docker Compose)](runbook.md).

## 1. System Architecture & Infrastructure Overview
- **Operating System:** Linux (Ubuntu)
- **Hostname:** `servicedesk-vm`
- **Assigned IP Address:** `156.35.165.47/24`
- **Hardware Resources:**
  - **CPU Cores:** `2`
  - **RAM:** `1.6 GiB`
  - **Storage:** `18 GB`

### 1.1 Component Diagram
```mermaid
flowchart LR
    Client["Web Browser / API Client"]
    Nginx["Nginx Reverse Proxy\n(TLS Termination)"]
    Gunicorn["Gunicorn WSGI Server\n(3 Workers)"]
    Flask["Flask Application\n(Web UI + REST API)"]
    DB[("PostgreSQL 18\n(servicedesk DB)")]

    Client --> Nginx
    Nginx --> Gunicorn
    Gunicorn --> Flask
    Flask --> DB
```

### 1.2 Communication & Port Flow Diagram
```mermaid
sequenceDiagram
    actor User as Client / Operator
    participant FW as UFW Firewall
    participant Nginx as Nginx (:80 / :443)
    participant WSGI as Gunicorn (127.0.0.1:8000)
    participant DB as PostgreSQL (127.0.0.1:5432)

    User->>FW: HTTP Request (:80)
    FW->>Nginx: Allow :80
    Nginx-->>User: 301 Moved Permanently (HTTPS)

    User->>FW: HTTPS Request (:443, TLSv1.2/1.3)
    FW->>Nginx: Allow :443
    Nginx->>WSGI: Proxy Pass HTTP (Loopback)
    WSGI->>DB: TCP/IP SQL Query (scram-sha-256)
    DB-->>WSGI: Result Set
    WSGI-->>Nginx: HTTP 200 / 201 JSON or HTML
    Nginx-->>User: Encrypted HTTPS Response
```

---

## 2. Phase 1: Machine Preparation & Hardening

### 2.1 System Updates, User Management & SSH
- System package index was updated and all packages were upgraded to their latest versions via `apt update && apt upgrade`.
- Hostname was configured to `servicedesk-vm` using `hostnamectl set-hostname`.
- Created a non-privileged system user `servicedesk` (`adduser --system --group --disabled-login servicedesk`) to run application services under the principle of least privilege.
- Remote SSH access on TCP port 22 was verified and restricted to default infrastructure access controls.
- Outbound network connectivity was confirmed via ICMP ping checks to external DNS resolvers.

### 2.2 Network Hardening & Port Justification
The network firewall (`ufw`) is configured with a strict `default deny incoming` policy. Only essential public web and management services are exposed externally, while backend database and application services remain strictly bound to `localhost`:

| Port | Protocol | Service | Exposure | Justification |
| :--- | :--- | :--- | :--- | :--- |
| **22** | TCP | SSH | Public | Remote VM administration and maintenance. |
| **80** | TCP | HTTP | Public | Public entry point for static assets and HTTP to HTTPS redirection. |
| **443** | TCP | HTTPS | Public | Secure entry point for Nginx reverse proxy serving Web UI and API endpoints. |
| **5432** | TCP | PostgreSQL | Internal (`localhost`) | Relational database engine, isolated from public access. |
| **8000** | TCP | REST API (Gunicorn / Flask) | Internal (`localhost`) | Application backend engine, accessible exclusively via Nginx proxy. |

#### Verification Evidences:
![UFW Firewall Status](images/01-phase1-ufw-status.png)

---

## 3. Phase 2: Database Service & Schema Design

### 3.1 Database Service & Dedicated Credentials
- Installed and configured **PostgreSQL** relational database engine.
- Created a dedicated database named `servicedesk`.
- Created an application-specific non-root user `servicedesk_user` with restricted access privileges on the `servicedesk` database. The application does not use administrative database credentials.

### 3.2 Schema Architecture & Entity Definitions
The database schema consists of three relational entities designed to handle user roles, ticket reporting, and comment threads:

- **`users` Table:** Stores user profile attributes (`id`, `name`, `email`, `created_at`).
- **`incidents` Table:** Stores incident tickets (`id`, `title`, `description`, `priority`, `status`, `created_at`, `updated_at`).
- **`comments` Table:** Stores discussion comments linked to specific incidents and users (`id`, `incident_id`, `user_id`, `comment`, `created_at`).

#### SQL Schema Definition File:
The table structures were initialized using `config/database/schema.sql`.

#### Verification Evidences:
- PostgreSQL database creation and schema assignment verified via `psql \dt` output.
![PostgreSQL Schema Verification](images/02-phase2-postgres-tables.png)

---

## 4. Phase 3: REST API Implementation

### 4.1 Backend Application Architecture
- Developed a Python Flask application following a modular Blueprint architecture (`src/api/`).
- Integrated **Flask-SQLAlchemy** ORM for PostgreSQL database interactions.
- Configured connection parameters to use the unprivileged `servicedesk_user` database account.

### 4.2 Endpoint Specifications & Verification
Implemented full CRUD operational endpoints:
- **`GET /api/users` & `POST /api/users`**: User profile query and creation.
- **`GET /api/incidents` & `POST /api/incidents`**: Incident management endpoints.
- **`GET /api/incidents/<id>` & `PUT /api/incidents/<id>` & `DELETE /api/incidents/<id>`**: Incident retrieval, status/priority update, and removal.
- **`GET /api/incidents/<id>/comments` & `POST /api/incidents/<id>/comments`**: Incident comment thread handlers.

### 4.3 Verification Evidence:
- Endpoints tested using `curl` HTTP requests against local Flask application service.
- Database operations confirmed with SQL table queries.

---

## 5. Phase 4: API Documentation (OpenAPI / Swagger)

### 5.1 Swagger UI Integration
- Integrated `flasgger` framework into the Flask application to provide interactive OpenAPI specification UI.
- Configured documentation routing under the `/apidocs` endpoint.

### 5.2 OpenAPI Docstrings Implementation
- Annotated all REST endpoints (`/api/users`, `/api/incidents`, `/api/incidents/<id>/comments`) with YAML-formatted OpenAPI specifications in `src/api/routes.py`.
- Defined explicit request body schemas, input parameters, and HTTP response codes (`200`, `201`, `400`, `404`, `409`).

### 5.3 Verification Evidence
- Verified endpoint browsing and schema validation through the interactive UI at `http://127.0.0.1:5000/apidocs`.
![Swagger UI OpenAPI Documentation](images/03-phase4-swagger-ui.png)

---

## 6. Phase 5: Web User Interface

### 6.1 Frontend Architecture
- Separated presentation layer from REST API logic by creating a dedicated `web` Blueprint (`src/web/`).
- Configured custom `static_url_path='/web/static'` to cleanly serve CSS and JavaScript assets alongside Jinja2 HTML templates.

### 6.2 Views & API Integration
- **Dashboard (`/`):** Displays a chronological table of all incidents with status/priority badges and a form to submit new incidents.
- **Incident Details (`/incidents/<id>`):** Displays full incident metadata, comment threads, and a comment submission form.
- **Client-Side Logic (`main.js`):** Intercepted form submissions using the JavaScript `fetch` API to send asynchronous `POST` JSON payloads directly to `/api/incidents` and `/api/incidents/<id>/comments`.
- Implemented an incident status update workflow on the detail view (`detail.html`), allowing operators to transition incidents across `OPEN`, `IN_PROGRESS`, `RESOLVED`, and `CLOSED` states via asynchronous `PUT /api/incidents/<id>` requests.

### 6.3 Verification Evidence
- Verified responsive CSS Grid/Flexbox layouts, static asset delivery, and end-to-end incident/comment creation via browser testing.
![Service Desk Web Dashboard](images/04-phase5-web-dashboard.png)
![Incident Details and Comments Thread](images/05-phase5-incident-details.png)

---

## 7. Phase 6: Production Deployment (Gunicorn, Systemd & Nginx)

### 7.1 WSGI Server & Process Management
- Installed **Gunicorn** inside the isolated virtual environment (`servicedesk-venv`) to handle concurrent HTTP requests across 3 worker processes.
- Created a custom `systemd` unit file (`config/systemd/servicedesk.service`) configured to run under the unprivileged `uo324701` user, ensuring automatic startup after PostgreSQL (`After=network.target postgresql.service`) and automatic recovery (`Restart=always`).

### 7.2 Nginx Reverse Proxy Configuration
- Installed and configured **Nginx** (`config/nginx/servicedesk.conf`) listening on port `80` and proxying traffic to Gunicorn on `127.0.0.1:8000`.
- Configured forwarding headers (`Host`, `X-Real-IP`, `X-Forwarded-For`, `X-Forwarded-Proto`) and static asset delivery.

### 7.3 Verification Evidence
- Confirmed active service status via `systemctl status servicedesk` and `nginx -t`.
- Verified end-to-end HTTP delivery of both Web UI (`/`) and REST API (`/api/incidents`) through Nginx on port `80`.

---

## 8. Phase 7: HTTPS / TLS Encryption

### 8.1 Self-Signed Certificate Generation
- Generated a 2048-bit RSA private key (`/etc/ssl/private/servicedesk.key`) and X.509 certificate (`/etc/ssl/certs/servicedesk.crt`) valid for 365 days using `openssl`.

### 8.2 Nginx TLS Termination & Redirection
- Updated `config/nginx/servicedesk.conf` with a dedicated HTTPS listener on port `443 ssl`.
- Enforced modern cryptographic standards (`TLSv1.2`, `TLSv1.3` and `HIGH:!aNULL:!MD5` ciphers).
- Configured port `80` to issue a permanent `301 Moved Permanently` redirect (`https://$host$request_uri`) for all unencrypted HTTP requests.

### 8.3 Verification Evidence
- Verified automatic HTTP-to-HTTPS redirection using `curl -I http://127.0.0.1:80/api/incidents`.
![HTTP-to-HTTPS redirection](images/07-phase7-http-to-https-redirection.png)
- Verified encrypted API and Web UI delivery over port `443` via `curl -k -i https://127.0.0.1:443/api/incidents` and browser testing.
![Nginx HTTPS Verification](images/06-phase7-https-verification.png)

---

## 9. Phase 8: Systemd Service Management & Lifecycle Control

### 9.1 Unit Standardization & Architectural Clarity
- Standardized the system unit file as `servicedesk-api.service` (`/etc/systemd/system/servicedesk-api.service`) to provide clear semantic separation between the backend application layer (`servicedesk-api`), the reverse proxy (`nginx`), and the persistence layer (`postgresql`).
- Enabled automatic startup on system boot via `systemctl enable servicedesk-api`, eliminating any reliance on manual terminal sessions.

### 9.2 Service Configuration & Fault Tolerance
- **Execution Context & Working Directory:** Configured the service to run under the unprivileged system account `User=uo324701` (`Group=www-data`) inside `/home/uo324701/service-desk-platform/src`, adhering to the principle of least privilege.
- **Environment Isolation:** Explicitly defined `PATH=/home/uo324701/servicedesk-venv/bin` and `FLASK_ENV=production` within the `[Service]` block to guarantee deterministic execution inside the isolated virtual environment.
- **Service Dependencies:** Configured both ordering (`After=network.target postgresql.service`) and hard dependency binding (`Requires=postgresql.service`), ensuring the API starts only after the network and database are ready and halts cleanly if the database becomes unavailable.
- **Automated Recovery:** Set `Restart=on-failure` with `RestartSec=5`, allowing `systemd` to automatically detect unexpected worker crashes and respawn the Gunicorn process within 5 seconds without interfering with intentional administrative stops (`systemctl stop servicedesk-api`).

### 9.3 Verification Evidence
- Verified full lifecycle management using `systemctl start`, `stop`, `restart`, and `status servicedesk-api`.
- Simulated a process crash (`kill -9 <PID>`) and confirmed via `systemctl status servicedesk-api` that `systemd` automatically spawned a new master process with an updated PID after 5 seconds.
![Simulating crash to show automatic recovery](images/08-phase8-automatic-recovery.png)

---

## 10. Phase 9: Logging & Diagnostic

### 10.1 Logging Architecture Across Components
Each layer of the distributed architecture records operational events to dedicated, persistent log streams:
1. **Nginx Reverse Proxy:** Configured dedicated directives `access_log /var/log/nginx/servicedesk_access.log;` and `error_log /var/log/nginx/servicedesk_error.log warn;` inside the HTTPS server block to isolate application traffic from default system sites.
2. **Application & WSGI Server (Gunicorn / Flask):** Updated `servicedesk-api.service` with `--access-logfile - --error-logfile - --log-level info`, streaming all HTTP worker transactions and Python tracebacks directly to `stdout`/`stderr`.
3. **Systemd (`journald`):** Captures service lifecycle events (starts, stops, worker PIDs, resource usage) and Gunicorn output, queryable via `journalctl -u servicedesk-api`.
4. **PostgreSQL Database:** Logs connection attempts, authentication failures, checkpoints, and SQL errors to `/var/log/postgresql/postgresql-18-main.log`.

### 10.2 Diagnostic Questions & Log Findings
- **What requests did the server receive?**
  Both `servicedesk_access.log` and `journalctl` recorded incoming client requests, including `GET /api/incidents HTTP/1.1` (returning `200`, 948 bytes) and `GET /api/incidents/99999 HTTP/1.1` (returning `404`, 207 bytes) from `127.0.0.1` via `curl/8.18.0`.
- **Did any HTTP error occur?**
  Yes. At `18:33:38 +0100`, requesting a non-existent resource (`/api/incidents/99999`) resulted in an HTTP `404 Not Found` status code logged in `servicedesk_access.log` (while `servicedesk_error.log` remained empty, confirming the reverse proxy itself operated without upstream failures).
- **When was the application started?**
  According to `journalctl -u servicedesk-api`, the service was restarted and initialized at `Nov 14 18:31:22`, spawning master process PID `620725` and three worker processes (`620727`, `620728`, `620729`) listening on `127.0.0.1:8000`.
- **When did an error occur and which component produced it?**
  - At `17:13:57.970 CET`, the **PostgreSQL** service logged `FATAL: password authentication failed for user "servicedesk_user"` during an interactive authentication test.
  - At `18:33:38 +0100`, the **Flask REST API** layer returned an HTTP `404` error for an invalid incident ID.

### 10.3 Verification Evidence
![Cross-Layer Logs Verification](images/09-phase9-logs-verification.png)

---

## 11. Phase 10: Security Hardening & Justification

### 11.1 Implemented Security Controls & Architectural Justification
1. **Host Firewall (`UFW`):** Configured default-deny incoming policy allowing external traffic exclusively on ports `22/tcp` (SSH), `80/tcp` (HTTP redirect), and `443/tcp` (HTTPS). This minimizes the network attack surface by blocking unauthorized port scans and direct access to internal services.
2. **Unprivileged Application Execution:** The `servicedesk-api` service executes under the non-root user `uo324701` rather than `root`. In the event of an application-level vulnerability, an attacker cannot gain administrative control over the host operating system.
3. **Dedicated Database User (Principle of Least Privilege):** The Flask backend connects to PostgreSQL using `servicedesk_user` with privileges restricted exclusively to the `servicedesk` database, preventing administrative actions (`SUPERUSER`, `CREATEDB`) or access to other databases.
4. **Internal Network Isolation of Database & WSGI:** Both PostgreSQL (`127.0.0.1:5432`) and Gunicorn (`127.0.0.1:8000`) bind strictly to the local loopback interface (`127.0.0.1`), guaranteeing they cannot be reached directly from external networks and forcing all external traffic through Nginx TLS termination.
5. **Restricted SSH Access:** Verified via `sshd -T` that SSH access relies on infrastructure-managed authentication controls and disables direct root password login (`PermitRootLogin prohibit-password` / `no`), preventing brute-force administrative compromises.
6. **Minimization of Running Services & Information Disclosure:** Audited active systemd units (`systemctl list-units --type=service --state=running`) to ensure no legacy or unnecessary services (such as Apache, FTP, or Telnet) are running. Additionally, enabled `server_tokens off;` in Nginx and restricted `src/config.py` permissions (`chmod 600`) to protect database credentials.
7. **End-to-End Transport Encryption (HTTPS):** Enforced TLSv1.2/TLSv1.3 encryption with strong cipher suites and automatic HTTP-to-HTTPS redirection (`301`), protecting API payloads and user data against eavesdropping and Man-in-the-Middle (MitM) attacks.
8. **Secrets Management & Credential Externalization:** Removed hardcoded database connection strings and Flask `SECRET_KEY` values from `src/config.py`. Stored sensitive runtime variables in `/etc/servicedesk.env` with restricted permissions (`chown root:uo324701`, `chmod 640`) and loaded them securely into the application process using the `EnvironmentFile=/etc/servicedesk.env` directive in `servicedesk-api.service`.

### 11.2 Verification Evidence
![Security Audit - File Permissions, Firewall, Sockets, and Process User](images/10-phase10-security-network-privileges.png)
![Security Audit - SSH Hardening and Active Systemd Services](images/11-phase10-security-ssh-services.png)

---

## 12. Phase 11: System Verification & Testing

To validate the reliability, integration, and security of the deployed platform, four structured test suites were executed:

### 12.1 Functional Testing (REST API CRUD)
- Verified all core incident and comment operations over HTTPS (`POST /api/incidents`, `GET /api/incidents`, `PUT /api/incidents/<id>`, `POST /api/incidents/<id>/comments`, and `DELETE /api/incidents/<id>`).
- Confirmed expected HTTP status codes (`201 Created`, `200 OK`, `404 Not Found`) and JSON payload persistence.

### 12.2 Integration Testing (`Web UI -> API -> PostgreSQL`)
- Submitted new incidents, updated workflow states (`OPEN` -> `IN_PROGRESS`), and posted comments through the web frontend (`https://127.0.0.1/`).
- Queried the `servicedesk` database directly via `psql` (both manually and within `scripts/run_tests.sh`) to confirm that UI and API actions propagated accurately into PostgreSQL tables without direct frontend-to-database coupling.

### 12.3 Recovery & Boot Persistence Testing
- Executed a controlled service restart (`systemctl restart servicedesk-api`) followed by a full virtual machine reboot (`sudo reboot`).
- Verified upon system startup (`systemctl is-active postgresql nginx servicedesk-api`) that all three stack layers initialized automatically and resumed serving HTTPS requests (`HTTP/1.1 200 OK`) with zero manual intervention.

### 12.4 Security Isolation Testing
- Attempted direct external connections to internal ports `5432` (PostgreSQL) and `8000` (Gunicorn) using `curl --connect-timeout 5`.
- Confirmed connection timeouts (`Connection timed out`), verifying that `UFW` firewall rules and loopback interface bindings (`127.0.0.1`) prevent unauthorized external access.

### 12.5 Verification Evidence
![Functional Testing - REST API CRUD Lifecycle](images/12-phase11-functional-crud.png)
![Integration Testing - Web UI Incident Creation](images/13-phase11-integration-web-create.png)
![Integration Testing - Web UI Incident Details, Status & Comment](images/14-phase11-integration-web-status-comment.png)
![Integration Testing - PostgreSQL Persistence Verification](images/15-phase11-integration-db.png)
![Security Testing - External Port Isolation from Remote Host](images/16-phase11-security-ports.png)
![Recovery Testing - Automatic Service Startup After VM Reboot](images/17-phase11-recovery-reboot.png)

## 13. Problems Encountered & Solutions Adopted

1. **Missing Status Transition Workflow in Web UI:**
   - *Problem:* While the REST API supported status updates (`PUT /api/incidents/<id>`), the initial web detail view (`detail.html`) only displayed the current status without allowing operators to modify it directly from the browser.
   - *Solution:* Added an interactive status selection form (`OPEN`, `IN_PROGRESS`, `RESOLVED`, `CLOSED`) to `detail.html` backed by an asynchronous `fetch` handler in `src/web/static/js/main.js` that invokes the REST API endpoint while maintaining strict decoupling from PostgreSQL.

2. **Hardcoded Credentials in Application Configuration:**
   - *Problem:* Storing database connection strings and Flask `SECRET_KEY` values inside `src/config.py` posed a security risk of exposing secrets in Git commit history.
   - *Solution:* Externalized all sensitive environment variables into `/etc/servicedesk.env` (`chown root:uo324701`, `chmod 640`) and configured `servicedesk-api.service` to load them at runtime via `EnvironmentFile=/etc/servicedesk.env`, adding `config/servicedesk.env.example` as a safe repository template.

3. **Nginx Version Information Disclosure:**
   - *Problem:* Default Nginx HTTP responses exposed the exact server version (`nginx/1.28.3 (Ubuntu)`) in the `Server` response header.
   - *Solution:* Enabled `server_tokens off;` in `/etc/nginx/sites-available/servicedesk` to suppress server version details during security hardening.