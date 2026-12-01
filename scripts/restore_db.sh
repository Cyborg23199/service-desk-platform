#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 ./backups/<backup_file>.dump" >&2
  exit 1
fi

BACKUP_FILE="$1"
DB_NAME="servicedesk"
DB_OWNER="servicedesk_user"

if [[ ! -f "${BACKUP_FILE}" ]]; then
  echo "ERROR: Backup file not found: ${BACKUP_FILE}" >&2
  exit 1
fi

START_NS="$(date +%s%N)"
echo "[$(date -Iseconds)] Starting disaster recovery restore from '${BACKUP_FILE}'..."


# 1. Verify checksum if present
if [[ -f "${BACKUP_FILE}.sha256" ]]; then
  echo "[$(date -Iseconds)] Verifying SHA-256 checksum..."
  EXPECTED_HASH=$(awk '{print $1}' "${BACKUP_FILE}.sha256")
  echo "${EXPECTED_HASH}  ${BACKUP_FILE}" | sha256sum -c -
fi

# 2. Stop API container to release active database connections cleanly
echo "[$(date -Iseconds)] Stopping servicedesk-api container..."
docker compose stop api

# 3. Terminate remaining sessions and recreate clean database
echo "[$(date -Iseconds)] Recreating database '${DB_NAME}'..."
docker exec -i servicedesk-db psql -U "${DB_OWNER}" -d postgres -v ON_ERROR_STOP=1 \
  -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${DB_NAME}' AND pid <> pg_backend_pid();" >/dev/null
docker exec -i servicedesk-db psql -U "${DB_OWNER}" -d postgres -v ON_ERROR_STOP=1 \
  -c "DROP DATABASE IF EXISTS ${DB_NAME};"
docker exec -i servicedesk-db psql -U "${DB_OWNER}" -d postgres -v ON_ERROR_STOP=1 \
  -c "CREATE DATABASE ${DB_NAME} OWNER ${DB_OWNER};"

# 4. Restore dump
echo "[$(date -Iseconds)] Restoring data with pg_restore..."
docker exec -i servicedesk-db pg_restore -U "${DB_OWNER}" --no-owner --role="${DB_OWNER}" -d "${DB_NAME}" < "${BACKUP_FILE}"

# 5. Start API container back up
echo "[$(date -Iseconds)] Starting servicedesk-api container..."
docker compose start api

END_NS="$(date +%s%N)"
ELAPSED_MS=$(( (END_NS - START_NS) / 1000000 ))
echo "[$(date -Iseconds)] Restore completed in ${ELAPSED_MS} ms."

sleep 3