#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
for mode in enabled disabled; do
    echo "Mock tests (assertions: $mode)"
    ./build-mock.sh -f -XNATDB_ASSERTIONS="$mode"
    ./bin/mock/test_mock
done
