#!/bin/sh
# Runs infra/k8s/database-setup.sh against a disposable PostgreSQL (the
# 02-database-setup CI job's service, superuser password in POSTGRES_PASSWORD), signed
# in as the platform provisions the login (swirl-cloud
# scripts/provision-postgres-login.py): CREATEDB and CREATEROLE only.
#
# Checks a new environment, a rerun with a new password, an environment whose
# role and database the platform created before (adopted by the login), and that
# the login cannot reach another environment's role or the platform's.
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SETUP="$ROOT/infra/k8s/database-setup.sh"
export PGHOST="${PGHOST:-127.0.0.1}" PGUSER=postgres PGCONNECT_TIMEOUT=5
SUPERUSER_PASSWORD="${POSTGRES_PASSWORD:?the disposable server superuser password}"
failures=0

fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
pass() { echo "PASS: $*"; }
# check DESCRIPTION ACTUAL EXPECTED
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got: $2)"; fi; }
# signs_in ROLE PASSWORD DATABASE: whether the role signs in
signs_in() { as_role "$1" "$2" "$3" 'SELECT 1' >/dev/null 2>&1 && echo yes || echo no; }
admin() { PGUSER=postgres PGPASSWORD="$SUPERUSER_PASSWORD" psql -X -qAt -v ON_ERROR_STOP=1 -d "${2:-postgres}" -c "$1"; }
as_role() { PGUSER="$1" PGPASSWORD="$2" psql -X -qAt -v ON_ERROR_STOP=1 -d "$3" -c "$4"; }
setup() {
  # setup ENVIRONMENT ROLE_PASSWORD [ROLE] [DATABASE]
  PGUSER="swirl_demo_app_$1_provisioner" PGPASSWORD="provisioner-$1-password" DB_USERNAME="${3:-swirl_demo_app_$1}" \
    DB_NAME="${4:-swirl_demo_app_$1}" DB_PASSWORD="$2" sh "$SETUP"
}
provisioner() {
  # What the platform creates (login_sql in provision-postgres-login.py).
  login="swirl_demo_app_$1_provisioner"
  admin "CREATE ROLE $login LOGIN NOSUPERUSER CREATEDB CREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5 PASSWORD 'provisioner-$1-password'"
  admin "ALTER ROLE $login SET createrole_self_grant = 'set, inherit'"
  admin "ALTER ROLE $login SET log_statement = 'none'"
  admin "ALTER ROLE $login SET log_min_error_statement = 'panic'"
}

for _ in $(seq 60); do pg_isready -q && break; sleep 1; done
pg_isready -q || { echo "The disposable PostgreSQL did not start" >&2; exit 1; }
# Every check below relies on the server checking passwords.
if PGPASSWORD=not-the-password psql -X -qAt -d postgres -c 'SELECT 1' >/dev/null 2>&1; then
  echo "The disposable PostgreSQL accepts a wrong password; its loopback sign-in must use scram-sha-256" >&2
  exit 1
fi
admin "CREATE ROLE keycloak LOGIN PASSWORD 'platform-role-password'"

# A new environment: the login creates the role and database.
provisioner int
setup int first-int-password >/dev/null
check "a new environment's role signs in to its database" \
  "$(as_role swirl_demo_app_int first-int-password swirl_demo_app_int 'SELECT current_user')" swirl_demo_app_int
as_role swirl_demo_app_int first-int-password swirl_demo_app_int "CREATE TABLE kept (id int); INSERT INTO kept VALUES (1)"
check "the role is capped and holds no extra rights" \
  "$(admin "SELECT rolconnlimit || ' ' || array_to_string(rolconfig, ',') || ' ' || (rolsuper OR rolcreatedb OR rolcreaterole)::text FROM pg_roles WHERE rolname = 'swirl_demo_app_int'")" \
  "30 idle_in_transaction_session_timeout=10min false"
check "other roles cannot connect to the database" \
  "$(admin "SELECT has_database_privilege('keycloak', 'swirl_demo_app_int', 'CONNECT')")" f

# A rerun keeps the data and moves the role to the current password.
setup int second-int-password >/dev/null
check "a rerun keeps the data and sets the current password" \
  "$(as_role swirl_demo_app_int second-int-password swirl_demo_app_int 'SELECT count(*) FROM kept')" 1
check "the previous password no longer signs in" "$(signs_in swirl_demo_app_int first-int-password swirl_demo_app_int)" no

# An environment from before the change: the platform created the role and
# database, then handed the role to the environment's login.
admin "CREATE ROLE swirl_demo_app_prod LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD 'existing-prod-password'"
admin "CREATE DATABASE swirl_demo_app_db OWNER swirl_demo_app_prod"
admin "REVOKE CONNECT ON DATABASE swirl_demo_app_db FROM PUBLIC"
as_role swirl_demo_app_prod existing-prod-password swirl_demo_app_db "CREATE TABLE orders (id int); INSERT INTO orders VALUES (7)"
provisioner prod
admin "GRANT swirl_demo_app_prod TO swirl_demo_app_prod_provisioner WITH ADMIN TRUE, SET TRUE, INHERIT TRUE"
setup prod existing-prod-password swirl_demo_app_prod swirl_demo_app_db >/dev/null
check "an adopted environment keeps its database, data and password" \
  "$(as_role swirl_demo_app_prod existing-prod-password swirl_demo_app_db 'SELECT id FROM orders')" 7

# The int login cannot reach the prod role, its database or the platform's roles.
if setup int stolen-password swirl_demo_app_prod swirl_demo_app_db >/dev/null 2>&1; then
  fail "the int login changed the prod role"
else
  pass "the int login cannot set another environment's role"
fi
check "the prod password is unchanged" "$(signs_in swirl_demo_app_prod existing-prod-password swirl_demo_app_db)" yes
for statement in "ALTER ROLE keycloak PASSWORD 'taken'" "DROP DATABASE swirl_demo_app_db" "GRANT keycloak TO swirl_demo_app_int_provisioner" \
                 "CREATE ROLE intruder SUPERUSER" "ALTER ROLE swirl_demo_app_prod CONNECTION LIMIT -1"; do
  if as_role swirl_demo_app_int_provisioner provisioner-int-password postgres "$statement" >/dev/null 2>&1; then
    fail "the int login ran: $statement"
  else
    pass "the int login is refused: $statement"
  fi
done

[ "$failures" -eq 0 ] || { echo "$failures database setup check(s) failed" >&2; exit 1; }
echo "Database setup checks passed."
