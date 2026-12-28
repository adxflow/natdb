#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# Use an empty disposable Oracle user/schema in an AL32UTF8 database.
export NATDB_ORACLE_HOST="${NATDB_ORACLE_HOST:-127.0.0.1}"
export NATDB_ORACLE_PORT="${NATDB_ORACLE_PORT:-1521}"
export NATDB_ORACLE_SERVICE="${NATDB_ORACLE_SERVICE:-FREEPDB1}"
export NATDB_ORACLE_USER="${NATDB_ORACLE_USER:-natdb}"
# Require an explicit password; never store real Oracle credentials.
: "${NATDB_ORACLE_PASSWORD:?Set NATDB_ORACLE_PASSWORD for the disposable test user}"
export NATDB_ORACLE_PASSWORD

printf 'Oracle test database: %s@%s:%s/%s\n' \
    "$NATDB_ORACLE_USER" "$NATDB_ORACLE_HOST" "$NATDB_ORACLE_PORT" "$NATDB_ORACLE_SERVICE"

# Test the SQL marker translator even without a database connection.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
"${CC:-cc}" -std=gnu11 -Wall -Wextra -Werror -I src/backend/oracle \
    tests/oracle/native/test_oracle_sql.c src/backend/oracle/natdb_oracle_sql.c -o "$tmp/test_oracle_sql"
"$tmp/test_oracle_sql"
rm -rf "$tmp"
trap - EXIT HUP INT TERM

for mode in enabled disabled; do
    echo "Oracle tests (assertions: $mode)"
    ./build-oracle.sh -f -XNATDB_ASSERTIONS="$mode"
    ./bin/oracle/test_database
    ./bin/oracle/test_strings
    ./bin/oracle/test_ada_types
    ./bin/oracle/test_oracle
    ./bin/oracle/hello
    ./bin/oracle/crud
    ./bin/oracle/transactions
done
