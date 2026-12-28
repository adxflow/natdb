#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
for mode in enabled disabled; do
    echo "SQLite tests (assertions: $mode)"
    ./build-sqlite.sh -f -XNATDB_ASSERTIONS="$mode"
    ./bin/test_database
    ./bin/test_strings
    ./bin/test_ada_types
    ./bin/test_sqlite
    ./bin/test_types
    ./bin/test_lifetime
    ./bin/hello
    ./bin/crud
    ./bin/transactions
done
