#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# The configured schema must be disposable, empty and utf8mb4.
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
