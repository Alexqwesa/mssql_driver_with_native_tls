#!/usr/bin/env bash
# For ephemeral GitHub-hosted runners only.
set -euo pipefail
: "${GITHUB_ENV:?Missing CI environment file}"
password="Aa1!$(openssl rand -hex 24)"
export MSSQL_SA_PASSWORD="$password" SQLCMDPASSWORD="$password"
printf '::add-mask::%s\n' "$password"
printf 'MSSQL_SA_PASSWORD=%s\nMSSQL_PASSWORD=%s\n' \
  "$password" "$password" >> "$GITHUB_ENV"
docker compose -f docker-compose.live.yml up -d --build
for server in mssql-dart-live mssql-dart-live-force-tls; do
  for attempt in {1..60}; do
    if docker exec -e SQLCMDPASSWORD "$server" /opt/mssql-tools18/bin/sqlcmd \
      -S localhost -U sa -Q 'SELECT 1' -No -C >/dev/null 2>&1; then
      break
    fi
    if ((attempt == 60)); then echo "SQL Server readiness timed out" >&2; exit 1; fi
    sleep 5
  done
done
