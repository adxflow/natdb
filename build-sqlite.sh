#!/bin/sh
set -eu
cd "$(dirname "$0")"
gprbuild -p -P natdb.gpr -XNATDB_BACKEND=sqlite "$@"
