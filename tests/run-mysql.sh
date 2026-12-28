#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# The configured schema must be disposable, empty and utf8mb4.
# Test defaults; override any setting in the environment.
export NATDB_MYSQL_HOST="${NATDB_MYSQL_HOST:-127.0.0.1}"
export NATDB_MYSQL_PORT="${NATDB_MYSQL_PORT:-3306}"
export NATDB_MYSQL_USER="${NATDB_MYSQL_USER:-natdb}"
export NATDB_MYSQL_DATABASE="${NATDB_MYSQL_DATABASE:-natdb}"

# Prompt once for both assertion modes. Never store or echo credentials.
# An explicitly set empty password is also allowed.
if [ "${NATDB_MYSQL_PASSWORD+x}" != x ]; then
    if [ ! -t 0 ]; then
        echo "Set NATDB_MYSQL_PASSWORD before running non-interactively (empty is allowed)." >&2
        exit 1
    fi
    saved_tty=$(stty -g)
    trap 'stty "$saved_tty" 2>/dev/null || :; printf "\n" >&2' 0
    trap 'exit 1' HUP INT TERM
    stty -echo
    printf 'MySQL password for %s@%s: ' "$NATDB_MYSQL_USER" "$NATDB_MYSQL_HOST" >&2
    IFS= read -r NATDB_MYSQL_PASSWORD
    stty "$saved_tty"
    trap - 0 HUP INT TERM
    printf '\n' >&2
fi
export NATDB_MYSQL_PASSWORD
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
