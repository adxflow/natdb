#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

backend=${1:-}
case "$backend" in
    sqlite) executable=./bin/test_bulk ;;
    memory) executable=./bin/memory/test_bulk ;;
    mysql)
        executable=./bin/mysql/test_bulk
        # Same disposable schema defaults as run-mysql.sh.
        export NATDB_MYSQL_HOST="${NATDB_MYSQL_HOST:-127.0.0.1}"
        export NATDB_MYSQL_PORT="${NATDB_MYSQL_PORT:-3306}"
        export NATDB_MYSQL_USER="${NATDB_MYSQL_USER:-natdb}"
        export NATDB_MYSQL_DATABASE="${NATDB_MYSQL_DATABASE:-natdb}"
        export NATDB_MYSQL_PASSWORD="${NATDB_MYSQL_PASSWORD-TESTPASSWORT}"
        ;;
    oracle)
        executable=./bin/oracle/test_bulk
        export NATDB_ORACLE_HOST="${NATDB_ORACLE_HOST:-127.0.0.1}"
        export NATDB_ORACLE_PORT="${NATDB_ORACLE_PORT:-1521}"
        export NATDB_ORACLE_SERVICE="${NATDB_ORACLE_SERVICE:-FREEPDB1}"
        export NATDB_ORACLE_USER="${NATDB_ORACLE_USER:-natdb}"
        : "${NATDB_ORACLE_PASSWORD:?Set NATDB_ORACLE_PASSWORD for the disposable test user}"
        export NATDB_ORACLE_PASSWORD
        ;;
    *)
        echo "Usage: $0 sqlite|memory|mysql|oracle [row_count >= 20]" >&2
        exit 1 ;;
esac
shift
for mode in enabled disabled; do
    echo "$backend bulk test (assertions: $mode)"
    "./build-$backend.sh" -f -XNATDB_ASSERTIONS="$mode" test_bulk.adb
    "$executable" "$@"
done
