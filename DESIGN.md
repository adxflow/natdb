# NATDB architecture

## Principles

- Ada 2012, limited interfaces and native Ada types.
- The backend contract lives in `src/backend/natdb-backend.ads` (spec only).
- Concrete backends are self-contained: no shared implementation or utility
  packages between drivers. Each backend validates its own SQL input.
- Drivers adapt to NATDB, not the other way around. Each C-backed driver
  owns a private, spec-only Native child package for its C ABI declarations;
  no C types in the common API.
- Connection and statement are independent objects. A connection can prepare
  multiple statements; do not share handles across tasks without synchronization.
- The abstract connection contract includes Open, Is_Open and Close. The
  parameterless Open uses the selected backend's default configuration; the
  concrete driver owns explicit opening parameters, since filename, host,
  authentication and connection properties vary. Open on an already-open
  connection raises Connection_Error and preserves the existing connection.
  Close is idempotent when already closed.
- Parameters and result columns are 1-based. Overloaded Set/Get use the native
  Ada types directly; SQL NULL is Set_Null/Is_Null, not an additional type.
- The seven NATDB data types are Integer_Type, Float_Type, Text_Type,
  Time_Type, Binary_Type, Boolean_Type and Decimal_Type. Boolean_Type is a
  subtype of Standard.Boolean, so data Set/Get uses it without conversion.
  Status predicates (Is_Open, Next, Is_Null) retain plain Ada Boolean.
- No universal SQL dialect, schema generator or additional type enum.

## Native ABI boundary

SQLite, MySQL and Oracle each have a private Native child package:

```text
NATDB.Backend
  SQLite
    Native
  MySQL
    Native
  Oracle
    Native
  Memory          (pure Ada SQL engine)
  Mock            (pure Ada test double)
```

Each Native specification holds only the driver's C imports and native ABI
constants. There is no Native body, shared Native package, or additional
abstract interface. The concrete backend owns SQL validation, state,
error translation, type conversion and connection/statement lifetimes.
SQLite imports libsqlite3 directly; MySQL and Oracle import their existing
backend-local C adapters. Calls are direct (for example
`Native.Prepare`), not wrapper calls. No public specification, backend
selection, build configuration or C adapter changes are required.

## Compile-time backend selection

The `NATDB_BACKEND` GPR scenario variable selects the concrete driver's source
directory, native regression tests and linker settings. Its object directory
is backend-specific.
Each backend directory provides a spec-only `NATDB.Backend.Selected` library
package renaming of its concrete native package. For example, the SQLite
selection renames `NATDB.Backend.SQLite`. The renaming makes the driver's
`Database_Type` and parameterless/default `Open` available under the same
names without a wrapper, registry, runtime backend identifier or factory.

Examples and shared conformance tests use `NATDB.Backend` and
`NATDB.Backend.Selected` for database operations. The shared type
and string tests use test-only `Test_Type_Schema` and `Test_String_Schema`
specs from the selected backend's test directory so native column mappings
and CLOB comparison syntax do not enter the common API. Drivers may offer additional connection
configuration; backend selection itself never depends on runtime configuration.
SQLite uses its default in-memory connection. MySQL's parameterless Open reads
`NATDB_MYSQL_HOST`, `NATDB_MYSQL_PORT`, `NATDB_MYSQL_USER`,
`NATDB_MYSQL_PASSWORD` and `NATDB_MYSQL_DATABASE`. The test runner defaults
to the disposable `natdb` test schema with a fixed local test password;
explicit settings override its defaults. The library's own default schema
remains `natdb_test`. Explicit Open overloads remain backend-specific. MySQL binaries use `bin/mysql/`; Oracle uses `bin/oracle/`; Mock binaries
use `bin/mock/`; Memory uses `bin/memory/`; SQLite retains `bin/`.

The examples use a portable subset of SQL (basic CREATE/DROP TABLE,
INSERT/UPDATE/DELETE/SELECT, INTEGER, VARCHAR, and explicitly bound
positional `?` parameters). The portable placeholder contract uses `?`
outside quoted strings, identifiers and comments; future drivers with other
native placeholders must translate them as needed. This is not a full SQL
dialect translator. Native driver-specific SQL can still be used by callers.

## Statement lifecycle

Prepare returns `Statement_Type'Class` by value using Ada build-in-place.
The concrete driver constructs its limited, controlled statement directly in
the caller's result object using an extended return statement. No statement
access type, manual disposal or backend package body is needed. A concrete
driver must finalize native resources on normal scope exit, unwinding and
failed statement construction. Finalization must not raise.

Use a separate declaration/block for each prepared statement. A limited
statement cannot be reassigned; use Reset to execute the same SQL again.
Close releases native resources early and is idempotent. Scope exit after
Close is safe. The connection must outlive all its statements; end their
scopes (or explicitly close them) before closing the connection.
Connection_Access is non-owning unless a concrete backend documents another
ownership contract.

Prepare accepts one SQL command. Set all parameters, including explicit NULL,
before Execute. Set retains its own bound data; callers may modify or discard
source buffers immediately after Set returns. Execute starts the statement and completes statements with no
result rows; Next exposes the first and subsequent rows. Get and Is_Null are
valid only after Next returns True. Next returns False at end, including for
writes, and remains False until Reset. Reset clears bindings, result state
and affected-row counts; all parameters must be set again. Close is valid after errors; automatic finalization always applies. Get rejects NULL and incompatible types. Overloaded
numeric literals should be qualified where required by Ada overload rules.

Use Affected_Rows after completion for a single INSERT/UPDATE/DELETE; it
counts matched rows for UPDATE even if values are unchanged. Drain a result
set (including DML RETURNING) before relying on the count. Close is not a
transaction rollback; do not interleave writes within an unfinished
write-result cursor. SQLite's native behavior applies to an early close.

Transactions are connection-wide, non-nested. Commit or Rollback after
successful Begin_Transaction. Rollback is safe if a native error already
aborted a transaction. Closing a connection with an uncommitted transaction
rolls it back in SQLite. Connection methods reject closed handles.

## SQLite type mapping

| NATDB type | SQLite storage | Notes |
| --- | --- | --- |
| Integer_Type | INTEGER | signed 64-bit |
| Float_Type | REAL | native double precision, not exact decimals |
| Decimal_Type | TEXT | use **TEXT affinity** explicitly (18 digits, 8 fractional); exact values, not SQL numeric arithmetic |
| Boolean_Type | INTEGER | only 0 and 1 |
| Text_Type | TEXT | UTF-8 bytes with explicit length, including NUL |
| Time_Type | TEXT | UTC ISO-like date/time with fractional seconds, Ada.Calendar range/precision |
| Binary_Type | BLOB | empty blob distinct from NULL |
| NULL | NULL | explicit Set_Null |

SQLite's NUMERIC or REAL affinity can convert decimal text to binary float;
use TEXT columns for exact decimal values. Decimal retrieval rejects REAL
and excess nonzero fractional digits, and accepts integer values in range.
SQL sorting/arithmetic on decimal text may differ from decimal arithmetic.
Get(Float_Type) also permits integer storage. Date/time mapping intentionally
uses the single Ada.Calendar.Time type; no custom civil-date records.

SQLite starts transactions with BEGIN and uses foreign keys and a 5-second
busy timeout. The native close fails while prepared native statements remain.
Connection finalization uses sqlite3_close_v2 for safe deferred native
cleanup, but applications must still end their statement scopes before
connection scope exit.

SQLite accepts positional ? placeholders natively. Other drivers adapt
the agreed portable subset; SQL syntax and additional capabilities may still
vary by database.

## MySQL backend

The MySQL implementation uses the native client prepared-statement API
(`mysql_stmt_prepare`, `mysql_stmt_bind_param`, `mysql_stmt_execute`,
`mysql_stmt_bind_result`, `mysql_stmt_fetch`). There is no SQL string
substitution or manual escaping of bound values. The client library's
`MYSQL_BIND`/metadata layouts vary between Oracle MySQL and MariaDB;
`natdb_mysql_native.c` compiles against the installed headers and exposes
opaque native handles through C imports in the private
`NATDB.Backend.MySQL.Native` specification. Ada retains the public interface,
build-in-place lifetimes, state and type rules in the concrete backend.

| NATDB type | Recommended MySQL column | Notes |
| --- | --- | --- |
| Integer_Type | BIGINT | signed; out-of-range unsigned results rejected |
| Float_Type | DOUBLE | native binary floating point |
| Decimal_Type | DECIMAL(18,8) | bound as exact decimal text, retrieved without float conversion |
| Boolean_Type | BOOLEAN / TINYINT | only 0 and 1 |
| Text_Type | VARCHAR / TEXT | utf8mb4, explicit lengths including NUL |
| Time_Type | VARCHAR(40) | UTC text preserves Ada fractional precision |
| Binary_Type | BLOB / LONGBLOB | exact bytes, empty distinct from NULL |
| NULL | NULL | explicit Set_Null |

Native DATETIME(6) and TIMESTAMP(6) can be read as UTC time and used for
representable values; those columns are limited to six fractional digits
and native date ranges. For full Ada.Calendar.Time precision use VARCHAR(40).
Exact decimal retrieval accepts DECIMAL, integer and valid decimal text;
floating-point storage and excess nonzero fractional digits are rejected.
Do not use FLOAT/DOUBLE or narrower DECIMAL columns for exact decimals.

The connection requests utf8mb4, UTC session time, strict SQL mode and
InnoDB as the default storage engine. The client is opened with
CLIENT_FOUND_ROWS so unchanged matched UPDATEs are counted. The schemas used
by examples/tests must themselves default to utf8mb4. MySQL DDL can cause
implicit commits; use the transaction methods for transaction control and
transactional tables. Explicit Close rejects outstanding statements;
automatic finalization defers the native close until outstanding statements
are released. Prepared results are buffered by the client so statements
on the same connection can be interleaved, with memory proportional to
result size. The common interface covers one result set per statement;
prepared multi-result procedures are outside this first implementation.
The native adapter tracks whether an executed result set is present,
separately from prepared column metadata. Reset frees only such a result
set before calling mysql_stmt_reset and clearing the owned bind buffers.
This avoids Connector/C errors for non-query, prepared-only and repeatedly
reset statements, while preserving cleanup of buffered query results.
A raw Execute consumes and discards results; use Prepare/Set for untrusted
values. Raw multi-statement execution is not enabled. The initial adapter
uses client-default security configuration without explicit TLS options;
remote deployments need a separate transport security review.

## Oracle Database backend

The OCI driver targets Instant Client 19c or newer, using its installed
header and library. Ada retains the existing class-wide statement return,
state machine, overloaded Set/Get and automatic finalization.
`natdb_oracle_native.c` owns OCI environment, service, statement and descriptor
handles, buffers and temporary LOBs. There is no public OCI type or registry.
The portable marker translator converts only unquoted `?` to unique
`:natdb_p_N` names; it recognizes doubled quotes, line/block comments and
Oracle alternative quoting with single-byte delimiters. It rejects native
bind markers, unterminated quotes/comments and unquoted semicolons. Bind
values are never substituted into SQL. Statements use OCIStmtPrepare2,
OCIBindByPos, OCIStmtExecute, OCIDefineByPos2 and OCIStmtFetch2.

| NATDB type | Recommended Oracle column | OCI parameter binding |
| --- | --- | --- |
| Integer_Type | NUMBER(19,0) | SQLT_INT, signed 64-bit |
| Float_Type | BINARY_DOUBLE | SQLT_BDOUBLE |
| Decimal_Type | NUMBER(18,8) | SQLT_CHR, exact decimal text |
| Text_Type | VARCHAR2 / CLOB | SQLT_CHR or SQLT_CLOB |
| Time_Type | TIMESTAMP(9) | SQLT_TIMESTAMP, native descriptor |
| Binary_Type | BLOB | SQLT_BLOB, temporary locator |
| Boolean_Type | NUMBER(1,0) | SQLT_INT, 0 or 1 |
| NULL | NULL | NULL indicator -1 |

The client environment uses AL32UTF8; the database should also use AL32UTF8.
Nonempty text up to 4000 bytes binds as SQLT_CHR with explicit length.
Empty or longer text binds as a temporary CLOB. **Use CLOB for any text
column requiring an empty value distinct from SQL NULL.** Oracle VARCHAR2
cannot represent empty text; assigning an empty CLOB to VARCHAR2 can still
produce NULL by native SQL conversion. The driver binds a non-NULL empty LOB,
does not substitute sentinel characters, and does not attempt to infer or
rewrite the destination schema. CLOB comparisons need native SQL such as
DBMS_LOB.COMPARE; the shared string test selects a matching test-only fixture.
BLOBs (even zero-byte values) bind as temporary native LOBs. The driver
copies inputs and reads complete current-row LOB contents into memory, not
a streaming public interface. Lengths are restricted by memory, OCI, the
column declaration and Ada array ranges.

NUMBER results use exact OCINumber conversions; floating point columns use
binary double. Integral NUMBER results with nonpositive/unspecified scale
can be read as Integer_Type if in range. Decimal text conversion uses
NLS_NUMERIC_CHARACTERS='.,' without intermediate binary float. Values
outside NATDB's range or with excess nonzero decimal scale are rejected.
TIMESTAMP(9) stores a UTC wall-clock value (not a time-zone-bearing value)
and uses a native descriptor with nanosecond precision; the session uses
UTC. Native DATE is read using a fixed session date format. TIMESTAMP WITH
TIME ZONE, NCLOB-specific semantics, Oracle LONG, user-defined types,
PL/SQL, OUT parameters, DML RETURNING and multiple result sets are outside
the first implementation.

Native statement metadata is populated on Execute for SELECT and remains
available until Reset or Close. OCI fetches results one row at a time; each
live statement has its own cursor. Reset releases and recreates the native
statement, clearing all bindings and metadata. Explicit Close rejects live
statements. Connection finalization rolls back and defers native shutdown
until outstanding statements are released. SELECT, INSERT, UPDATE, DELETE,
MERGE and CREATE/ALTER/DROP are the initial SQL subset. Oracle starts
transactions on writes; standalone DML uses OCI_COMMIT_ON_SUCCESS, while
Begin_Transaction turns that off until Commit or Rollback. DDL in an
explicit transaction is rejected to avoid Oracle's implicit commit.
Do not use SQL transaction-control commands; use the Ada methods.
No explicit TLS/TCPS options are provided; use a local test server until
remote transport configuration has been reviewed.

Parameterless Open reads NATDB_ORACLE_HOST, NATDB_ORACLE_PORT,
NATDB_ORACLE_USER, NATDB_ORACLE_PASSWORD and NATDB_ORACLE_SERVICE; defaults
are 127.0.0.1, 1521, natdb, empty password and FREEPDB1 respectively.
The test runner requires a supplied disposable password. Oracle SQL and type
fixtures do not change the common interface.

User-provided Linux GNAT/GPRbuild output on 2026-12-28 confirms that commit
`8648fe0` built the OCI adapter against the Oracle Instant Client SDK and
passed the Oracle SQL marker tests, all four Ada test programs and three
examples in both assertion modes against Oracle AI Database 26ai Free
(23.26.4.0.0). This includes 22 string/parameter cases, nine typed round-trip
rows, native types, transactions and lifetime tests. No compiler warnings or
test failures appear in the supplied output. Oracle MySQL server verification
is still a separate pending item.

## Mock backend

The Mock backend is a test double, not an in-memory SQL engine. It has no C
imports, external database library, server, SQL parser or table storage.
Script expectations in FIFO Prepare order with exact SQL and expected
parameter values; attach predefined result rows and column names with Add_Row.
Raw connection Execute uses a prepared statement and discards its result.
Every expectation must be executed (including an injected execution failure)
at least once. Reset clears bindings and replays the same script. Verify
rejects queued/unfulfilled expectations, live statements, open transactions
and unused one-shot faults. SQL comparisons are byte exact, not normalized.

Fixture values are private, typed mock-only helpers. Bindings and results
are copied into ordinary Ada standard-library containers; all seven typed
Set/Get overloads and explicit NULL are implemented. Mock transactions only
track the abstract lifecycle; they do not implement database isolation or
rollback of data. Fail_Next injects Open, Prepare, Execute, Next, Begin,
Commit or Rollback failures. Connection Close rejects live statements.
A protected table of internal lifetime tokens shares only counters and
fault flags; it is not a backend-selection registry. Finalization invalidates
the owner and releases the token when the last statement is closed.
No unchecked access, statement allocation/disposal or unchecked deallocation
is needed. The connection must still outlive its statements in valid use.

The Mock own suite uses class-wide dispatch, exact scripted parameters and
results, all seven typed Set/Get overloads, NULL/empty distinction, reset,
metadata, wrong SQL/parameters, one-shot faults and defensive lifetimes.
The real SQLite/MySQL conformance tests do not run against Mock because
their SQL requires a real engine. Do not treat scripted success as a
database integration test.

## Memory backend

Memory implements the same Connection_Type and Statement_Type interfaces,
without native imports or server configuration. It is not Mock: SQL is
actually parsed and executed on independent databases owned by Open/Close.

The concrete backend uses private discriminated Ada records for typed
values, including distinct unbound and NULL states. Private child packages
separate Lexer, Parser, Values, Storage, Executor and Persistence. Tables and
rows are standard Ada containers; the parse tree uses an arena of
condition nodes. Prepare owns a command, typed bindings and result rows.
Execution validates schema references and bindings; Reset clears bindings,
results and execution state. Results are materialized and remain valid
across later writes by other statements on the open connection.

A protected map owns connection state, addressed through stable IDs.
No statement or connection access value is required; explicit Close rejects
live statements, and finalization invalidates them safely. Write commands
use a complete candidate database and publish it only on success. Begin
takes a separate snapshot and saves the dirty flag; Rollback restores both,
including DDL. Nested transactions are rejected. Parameterless Open keeps
a private transient database. The concrete Open(Filename) overload adds
optional snapshot persistence without changing the common interface.

File mode is deliberately write-back: Execute modifies RAM, Commit saves
dirty tables before ending a transaction, and explicit Close saves dirty
standalone changes (the pre-transaction snapshot if a transaction is
still open). Rollback never writes. Failed save leaves the connection and
transaction available for retry or rollback. The protected map reserves
the connection during a save, but Persistence performs all file I/O
outside protected actions. File-mode Finalize releases the reservation
without implicitly saving unsynced changes or swallowing write failures.

Persistence uses Ada.Streams.Stream_IO and versioned native vector stream
attributes, including a header and end marker. The companion files
Filename.tmp and Filename.bak are reserved. A complete temporary snapshot
is closed before moving the old file to its backup and publishing the new
file. Open recovers a valid backup when the primary is missing; invalid
primary input is rejected rather than silently replaced. No last valid
snapshot is intentionally truncated. This is a local trusted-file format
with no cross-runtime guarantee, no checksum, no synchronization against
other processes or aliased paths and no guarantee of power-loss durability.

The initial SQL subset and deliberate restrictions are in
[MEMORY_SQL.md](MEMORY_SQL.md). The common API is unchanged. The strategy
prioritizes correctness over performance; there is no query optimizer or
index, and database copies make large workloads unsuitable for now.

## Verification

User-provided Linux GNAT/GPRbuild output on 2026-12-28 confirms that commit
`a29135c` compiled, bound and linked all nine programs and passed all six
automated tests and three examples in both assertion modes (enabled and
disabled). The shared string suite passed 22 cases, including SQL-like
input as bound data, and the shared Ada type suite passed nine rows covering
all typed Set/Get overloads. The SQLite-specific CRUD, transaction, type
(including embedded text NUL) and build-in-place/lifetime tests also passed.
A separate build and invocation of `test_ada_types` passed again. No compiler
warnings, errors or test failures appear in the supplied output. Other platforms were not verified by this SQLite run.

The shared type test uses backend-specific test-only DDL (`Test_Type_Schema`)
while its test logic and prepared statements are database-independent.

The MySQL native adapter compiles with `gcc -std=gnu11 -Wall -Wextra -Werror`
against MariaDB Connector/C 3.4.10 headers and links against the matching
installed client library. Local C-level checks passed for copied text and
numeric parameters, empty binary vs NULL, metadata and connection-failure
cleanup. Shell syntax checks passed. User-provided Linux GNAT/GPRbuild
output on 2026-12-28 confirms that all seven MySQL programs compiled, bound
and linked, including the native C adapter in the forced assertion-enabled
build, without reported compiler warnings. User-provided Linux output on 2026-12-28 for the updated test runner
confirms successful compilation, binding and linking of all seven programs
and successful execution against MariaDB in both assertion modes. All four
test programs and three examples passed, including 22 string/parameter cases,
nine typed round-trip rows covering all Set/Get overloads, native types,
transactions and lifetime management. No warnings or failures were reported.
Exact server and client versions were not reported; Oracle MySQL server
verification remains pending.

The common connection lifecycle now includes the abstract parameterless
`Open`, `Is_Open` and `Close`. Driver-specific explicit Open overloads
remain available. The shared `test_database` exercises Open/Close through
`Connection_Type'Class`, a duplicate open, idempotent close and reopening.
User-provided Linux GNAT/GPRbuild output on 2026-12-28 confirms that
`5862064` compiled, bound and linked all nine SQLite programs and passed all
six automated tests and three examples in both assertion modes. This includes
the class-wide Open/Close lifecycle extension, 22 string/parameter cases and
nine typed round-trip rows. No compiler warnings, errors or test failures
appear in the supplied output.

The pure Ada Mock backend implements all 31 abstract NATDB operations.
User-provided Linux GNAT/GPRbuild output on 2026-12-28 confirms that
`e8b9b03` compiled, bound, linked and passed the Mock type, expectation,
fault and lifetime tests in both assertion modes (enabled and disabled).
The explicit unbound-value initialization fixes the earlier reset regression;
partially rebound multi-parameter statements are also covered. No compiler
warnings, errors or test failures appear in the successful supplied output.
This verifies the Mock backend, not SQL execution or transaction semantics
on a real database. The MySQL backend passed the full suite against MariaDB in both assertion
modes; Oracle MySQL remains separately unverified.

The `Float_Type`, `Time_Type` and `Boolean_Type` naming migration has been
checked statically across all four backends. The shared type test and Mock test
cover Boolean true, false, SQL NULL and invalid integer Boolean values. Re-run
the backend test suites after this migration; no new native test run is claimed.

The initial Memory implementation was built locally on Linux x86_64 using
GNAT 14.2.0 and GPRbuild with a local toolchain configuration on 2026-12-28.
`./tests/run-memory.sh` completed in both assertion modes: four automated
tests (including 22 string/parameter cases, nine typed rows and Memory SQL,
constraint, atomicity, transaction and lifetime regressions) and three
examples passed. No compiler warnings or test failures were reported.
SQLite (six tests and three examples) and Mock (its own regression suite)
also passed locally in both assertion modes after Memory integration. The
MySQL and Oracle servers were not rerun in this local environment.

A repeat run on 2026-12-28 against local MariaDB 11.8.9 and MariaDB
Connector/C 3.4.10 exposed a MySQL Reset regression: mysql_stmt_free_result
returned "Statement has no result set" on an INSERT and on prepared-only
or already reset statements. The native adapter now tracks actual result
sets separately from column metadata and frees them only when present.
With GNAT 14.2.0/GPRbuild all four MySQL tests and three examples passed
in both assertion modes, including new regressions for prepared-only,
repeated, failed-execution, partial-result and empty-result resets. The
native adapter also passed a strict C syntax check (-Wall -Wextra -Werror).
Oracle MySQL server and Oracle Database server were not rerun for this fix.

The initial Memory file persistence implementation was verified locally on
Linux x86_64 with GNAT 14.2.0/GPRbuild on 2026-12-28. The Memory runner passed
five automated test programs, a separate cross-process reopen invocation
and three examples in both assertion modes, including exact round trips of
all seven types, empty versus NULL, save boundaries, dirty-state rollback,
retry after failed Commit/Close, backup recovery and rejection of malformed
or truncated snapshots. SQLite, Mock and MySQL/MariaDB 11.8.9 with
Connector/C 3.4.10 passed their full suites in both assertion modes.
The Oracle C marker test passed; the Oracle database server suite was not
rerun locally. No build warnings or test failures were reported in these
successful runs.

The Native ABI split on 2026-12-29 preserves all 89 C imports (30 SQLite,
27 MySQL, 32 Oracle), including signatures and external symbol names.
GNAT 14.2.0/GPRbuild built and ran the SQLite, MySQL/MariaDB 11.8.9,
Memory and Mock regression suites in both assertion modes. SQLite and
MySQL also passed the 10,000-row bulk workload in both modes. Oracle's
Ada backend, Native spec, shared database and bulk tests, and Oracle
regression unit compiled in both modes; its standalone C marker test
passed. Full OCI C adapter compilation, linking and Oracle server
execution remain pending for this change; no live Oracle run is claimed.
