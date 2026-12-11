#!/bin/sh
# Creates this environment's PostgreSQL role and database, or brings existing
# ones up to date; Flyway then owns the schema inside the database.
#
# It signs in with the environment's provisioning login, which the platform
# provides at Vault apps/swirl-demo-app/<env>/postgres-admin
# (swirl_demo_app_<env>_provisioner): it may create databases and roles and
# manage only those it created or was given, and the server keeps its statements
# out of its log. The role's name and password come from
# apps/swirl-demo-app/<env>/database, as for the application, and the database
# name from DB_NAME. Nothing is dropped or emptied, so a rerun keeps the data.
#
# Run by the swirl-demo-app-db-setup Job before each rollout, and by the
# 02-database-setup CI job against a disposable PostgreSQL
# (infra/scripts/test-database-setup.sh).
set -eu

: "${PGHOST:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${DB_NAME:?}" "${DB_USERNAME:?}" "${DB_PASSWORD:?}"
case "$DB_NAME$DB_USERNAME" in
  *[!a-z0-9_]*) echo "DB_NAME and DB_USERNAME must be lowercase SQL identifiers" >&2; exit 2 ;;
esac
export PGCONNECT_TIMEOUT=10

# The platform's network policy admits a new pod a few seconds after it starts, so
# the first connections from this Job's pod can be refused (swirl-cloud TODO, Bugs:
# new pods are refused for their first seconds). Wait for the server, up to a minute.
tries=0
until PGDATABASE=postgres pg_isready -q -t 2; do
  tries=$((tries + 1))
  [ "$tries" -lt 30 ] || { echo "PostgreSQL at $PGHOST did not answer within a minute" >&2; exit 1; }
  sleep 2
done

# Values reach psql through the environment (\getenv), never its arguments, and
# format() quotes them. Terse errors never echo a statement, which could hold the
# password.
echo "Creating role $DB_USERNAME and database $DB_NAME if needed..."
PGDATABASE=postgres psql -X -q -v ON_ERROR_STOP=1 <<'SQL'
\set VERBOSITY terse
\getenv role DB_USERNAME
\getenv database DB_NAME
\getenv password DB_PASSWORD
SELECT format('CREATE ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS', :'role')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'role')
\gexec
-- The current password, and the shared server's caps: one environment cannot take
-- every connection, and a transaction left open cannot hold locks for long.
SELECT format('ALTER ROLE %I LOGIN PASSWORD %L CONNECTION LIMIT 30', :'role', :'password')
\gexec
SELECT format('ALTER ROLE %I SET idle_in_transaction_session_timeout = %L', :'role', '10min')
\gexec
SELECT format('CREATE DATABASE %I OWNER %I', :'database', :'role')
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'database')
\gexec
SELECT format('REVOKE CONNECT, TEMPORARY ON DATABASE %I FROM PUBLIC', :'database')
\gexec
SELECT format('GRANT CONNECT, TEMPORARY ON DATABASE %I TO %I', :'database', :'role')
\gexec
SQL

echo "Granting the public schema to $DB_USERNAME only..."
PGDATABASE="$DB_NAME" psql -X -q -v ON_ERROR_STOP=1 <<'SQL'
\set VERBOSITY terse
\getenv role DB_USERNAME
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
SELECT format('GRANT USAGE, CREATE ON SCHEMA public TO %I', :'role')
\gexec
SQL

echo "Checking that $DB_USERNAME signs in to $DB_NAME..."
current="$(PGUSER="$DB_USERNAME" PGPASSWORD="$DB_PASSWORD" PGDATABASE="$DB_NAME" psql -X -qAt -c 'SELECT current_user')"
[ "$current" = "$DB_USERNAME" ] || { echo "$DB_USERNAME could not sign in to $DB_NAME" >&2; exit 1; }
echo "Database setup complete."
