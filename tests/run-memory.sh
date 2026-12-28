#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
for mode in enabled disabled; do
    echo "Memory tests (assertions: $mode)"
    ./build-memory.sh -f -XNATDB_ASSERTIONS="$mode"
    ./bin/memory/test_database
    ./bin/memory/test_strings
    ./bin/memory/test_ada_types
    ./bin/memory/test_memory
    # Each assertion mode gets its own disposable directory.
    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' EXIT HUP INT TERM
    ./bin/memory/test_memory_persistence "$tmp"
    ./bin/memory/test_memory_persistence "$tmp" read
    rm -rf -- "$tmp"
    trap - EXIT HUP INT TERM
    ./bin/memory/hello
    ./bin/memory/crud
    ./bin/memory/transactions
done
