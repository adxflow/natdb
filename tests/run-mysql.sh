#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# The configured schema must be disposable, empty and utf8mb4.
# Test defaults; override any setting in the environment.
export NATDB_MYSQL_HOST="${NATDB_MYSQL_HOST:-127.0.0.1}"
export NATDB_MYSQL_PORT="${NATDB_MYSQL_PORT:-3306}"
export NATDB_MYSQL_USER="${NATDB_MYSQL_USER:-natdb}"
export NATDB_MYSQL_DATABASE="${NATDB_MYSQL_DATABASE:-natdb}"

# Local disposable test password; override for other environments.
export NATDB_MYSQL_PASSWORD="${NATDB_MYSQL_PASSWORD-TESTPASSWORT}"
printf 'MySQL test database: %s@%s:%s/%s\n' \
    "$NATDB_MYSQL_USER" "$NATDB_MYSQL_HOST" "$NATDB_MYSQL_PORT" "$NATDB_MYSQL_DATABASE"

for mode in enabled disabled; do
    echo "MySQL tests (assertions: $mode)"
    ./build-mysql.sh -f -XNATDB_ASSERTIONS="$mode"
    ./bin/mysql/test_database
    ./bin/mysql/test_strings
    ./bin/mysql/test_ada_types
    ./bin/mysql/test_mysql
    ./bin/mysql/hello
    ./bin/mysql/crud
    ./bin/mysql/transactions
done
