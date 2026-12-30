# NATDB — Native Ada Database Toolkit

A lightweight, database-independent Ada toolkit providing a unified, type-safe,
object-oriented SQL interface with native database backends.

NATDB is independent of [NAT](https://github.com/adxflow/nat) and IMO. Its
backend contract is defined in Ada, not by a particular database's C API.

The seven native data types are `Integer_Type`, `Float_Type`, `Text_Type`,
`Time_Type`, `Binary_Type`, `Boolean_Type` and `Decimal_Type`. The latter
is decimal fixed point; `Boolean_Type` is a subtype of Ada Boolean. The
status functions retain ordinary Boolean results.

## Status

Initial development version **0.1.0**. SQLite is the verified reference backend.
MySQL is implemented as a second backend using the native C prepared-statement
API (Oracle MySQL client or MariaDB Connector/C); the full suite passed against
MariaDB. Oracle MySQL server verification remains pending. Mock is a verified pure Ada scripted test double, not a SQL database.
The native Oracle Database OCI backend passed the full suite against Oracle
AI Database 26ai Free. Memory is a native Ada 2012 relational in-memory SQL
backend, independent of external database libraries. PostgreSQL, Firebird,
DuckDB and ODBC remain possible future backends.

## Build and test

On Debian/Ubuntu install GNAT, GPRbuild and a modern SQLite development library
(SQLite >= 3.37 for the 64-bit change-count API):

```sh
sudo apt install gnat gprbuild libsqlite3-dev
./build.sh -XNATDB_BACKEND=sqlite
# or ./build-sqlite.sh
./tests/run.sh
./bin/hello
./bin/crud
./bin/transactions
```

The test script runs with assertions both enabled and disabled, like NAT.

The backend is selected **at compile time** by `NATDB_BACKEND` in
`natdb.gpr`. SQLite is the default; `mysql` selects the native MySQL driver,
`oracle` selects the native Oracle OCI driver, `memory` selects the native Ada
SQL engine, and `mock` selects the Ada-only test double.
Each driver provides its own `NATDB.Backend.Selected` library-unit package
renaming and the common concrete type `Database_Type`. Only the selected
driver's source directory and linker settings are included. There is no
runtime driver selection. The examples and shared tests use the public
`NATDB.Connections` and `NATDB.Selected` packages, basic SQL and 1-based
positional `?` parameters. The common connection lifecycle (`Open`,
`Is_Open`, `Close`) also dispatches through `Connection_Type'Class`;
explicit connection options remain native.

## Public API

Applications can depend exclusively on the public names under `src/public`:

| Public package | Purpose |
| --- | --- |
| `NATDB.Connections` | Common types, exceptions, connection and statement operations |
| `NATDB.Selected` | Compile-time selected concrete database package |
| `NATDB.SQLite` | SQLite connection, including explicit filename Open |
| `NATDB.MySQL` | MySQL/MariaDB connection, including host and authentication |
| `NATDB.Oracle` | Oracle OCI connection, including service name |
| `NATDB.Memory` | Native Ada in-memory/file connection |
| `NATDB.Mock` | Scripted test connection |

All seven packages are spec-only Ada package renamings. They refer to the
original declarations, not wrappers, additional objects or new types. The
existing `NATDB.Backend` and `NATDB.Backend.Selected` names remain available
for existing clients. The GPR project excludes public aliases of unselected
drivers; a build selects exactly one driver.

Use the shared package for backend-independent operations, and either
`NATDB.Selected.Database_Type` for portable construction or the matching
named package for an explicit connection. For example, with the SQLite build:

```ada
with NATDB.Connections; use NATDB.Connections;
with NATDB.SQLite;

procedure Example is
   DB : NATDB.SQLite.Database_Type;
begin
   DB.Open (":memory:");
   declare
      Stmt : Statement_Type'Class := DB.Prepare ("SELECT 1");
   begin
      Stmt.Execute;
      if not Stmt.Next or else Integer_Type'(Stmt.Get (1)) /= 1 then
         raise Program_Error with "Unexpected query result";
      end if;
   end;
   DB.Close;
end Example;
```

The same `Connection_Type'Class` accepts a connection from any supported
driver without conversion. Native dependencies and explicit opening
parameters remain driver-specific.

Examples create and drop their own `natdb_...` tables. Run them on a
disposable database; SQLite opens an in-memory database by default.

### MySQL

Install a native client development package (Debian/Ubuntu example):

```sh
sudo apt install gnat gprbuild gcc pkg-config default-libmysqlclient-dev
./build-mysql.sh
```

The build script discovers `mysqlclient` or MariaDB Connector/C via pkg-config
(or the corresponding client config utility). Other installations may set
`NATDB_MYSQL_CFLAGS` and `NATDB_MYSQL_LIBS` explicitly. MySQL executables go in
`bin/mysql/`, so switching backends cannot accidentally reuse SQLite programs.

Use a **dedicated disposable, empty test schema** with `utf8mb4` and InnoDB.
For a local test server, run as a database administrator (local disposable test account):

```sql
CREATE DATABASE natdb CHARACTER SET utf8mb4;
CREATE USER 'natdb'@'127.0.0.1' IDENTIFIED BY 'TESTPASSWORT';
GRANT ALL PRIVILEGES ON natdb.* TO 'natdb'@'127.0.0.1';
```

The test runner defaults to `natdb@127.0.0.1:3306/natdb` with the fixed
local test password `TESTPASSWORT`, without prompting. Only use a disposable test schema:

```sh
./tests/run-mysql.sh
```

All settings can be overridden with environment variables, including
`NATDB_MYSQL_PASSWORD` (an explicitly empty value is allowed). The fixed
password in the runner is public test data; never reuse it for real accounts. To run individual executables
outside the test runner, configure the environment yourself; the library's
parameterless Open still defaults to schema `natdb_test`:

```sh
export NATDB_MYSQL_HOST=127.0.0.1 NATDB_MYSQL_PORT=3306
export NATDB_MYSQL_USER=natdb NATDB_MYSQL_DATABASE=natdb
read -r -s -p 'MySQL password: ' NATDB_MYSQL_PASSWORD; echo
export NATDB_MYSQL_PASSWORD
./bin/mysql/hello
```

Applications can also call `NATDB.MySQL.Open` with explicit host,
user, password, database and port. The common examples and three shared conformance tests use the same test
logic (native schema fixtures where necessary). The native tests additionally exercise
matched updates, transactions, native DATETIME(6), long and NUL-containing
text, multiple live statements, reset and automatic finalization. The initial
adapter has no custom TLS/authentication configuration; use a local test server
for verification and configure/review transport security before remote use.

### Oracle Database (OCI)

Install GNAT/GPRbuild, GCC and the matching Linux x86-64 **Basic + SDK**
packages of [Oracle Instant Client](https://www.oracle.com/database/technologies/instant-client/downloads.html).
The OCI API target is 19c or newer. Extract the packages into the same
directory; install any runtime dependencies required by your client version
(e.g. libaio). On Linux Mint, Oracle Database Free in a Docker/Podman
container is a convenient test server; follow the
[official container instructions](https://container-registry.oracle.com/ords/ocr/ba/database/free).

```sh
export NATDB_ORACLE_HOME=/opt/oracle/instantclient_23_26  # adjust
export LD_LIBRARY_PATH="$NATDB_ORACLE_HOME${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
./build-oracle.sh
```

The build links `libclntsh.so` against `sdk/include/oci.h`. Other
installations may supply `NATDB_ORACLE_CFLAGS` and `NATDB_ORACLE_LIBS`
explicitly. Oracle executables are in `bin/oracle/`. Neither the OCI SDK
nor Oracle binaries are bundled.

Use a dedicated empty disposable schema in an AL32UTF8 database. Oracle
Database Free normally uses the service `FREEPDB1`, port 1521. In that PDB,
as an administrator, create a test user (choose a local test password):

```sql
CREATE USER natdb IDENTIFIED BY "ReplaceWithTestPassword"
    DEFAULT TABLESPACE USERS QUOTA 100M ON USERS;
GRANT CREATE SESSION, CREATE TABLE TO natdb;
```

Then run:

```sh
export NATDB_ORACLE_HOST=127.0.0.1 NATDB_ORACLE_PORT=1521
export NATDB_ORACLE_SERVICE=FREEPDB1 NATDB_ORACLE_USER=natdb
read -r -s -p 'Oracle test password: ' NATDB_ORACLE_PASSWORD; echo
export NATDB_ORACLE_PASSWORD
./tests/run-oracle.sh
```

The password is supplied explicitly, not hardcoded. The parameterless
Open reads those environment variables; the concrete Open also accepts
host, user, password, service and port (1521 by default). The same three
examples and shared conformance tests are selected at compile time. The
runner additionally exercises the OCI-specific lifecycle, native types,
long/empty LOBs and positional-marker scanner in both assertion modes
(the standalone C scanner runs once before the Ada builds).

Use CLOB rather than VARCHAR2 when empty text must be distinct from NULL.
Oracle's VARCHAR2 cannot store that distinction. Text comparisons in the
Oracle string test use DBMS_LOB.COMPARE. See DESIGN.md and the backend
specification for type mappings, supported statements and compatibility
limits.

User-provided Linux GNAT/GPRbuild output on 2026-12-28 confirms that commit
`8648fe0` built the OCI adapter against the Oracle Instant Client SDK and
passed the Oracle SQL marker tests, all four Ada test programs and three
examples in both assertion modes against Oracle AI Database 26ai Free
(23.26.4.0.0). This includes 22 string/parameter cases, nine typed round-trip
rows, native types, transactions and lifetime tests. No compiler warnings or
test failures appear in the supplied output. Oracle MySQL server verification
is still a separate pending item.

### Memory (Ada-only SQL engine)

The Memory backend needs GNAT and GPRbuild only. No C library, database
server, connection configuration or file is needed.

```sh
./build-memory.sh
./tests/run-memory.sh
./bin/memory/crud
```

All existing SQL examples and shared conformance tests run unchanged.
Memory implements six SQL statements, typed parameters and values, SQL NULL,
simple constraints, sorting, DISTINCT, COUNT(*) and real transactions.
Parameterless Open creates an isolated, temporary in-memory database.
The concrete Memory backend also accepts a filename, keeping the entire
database in RAM and writing a complete snapshot at explicit Commit or Close:

```ada
-- Using a fresh file for the example:
DB.Open ("people.natdb");
DB.Execute ("CREATE TABLE Person (Id INTEGER PRIMARY KEY)");
DB.Execute ("INSERT INTO Person VALUES (1)");
DB.Close; -- Save pending standalone changes.

DB.Open ("people.natdb"); -- Load existing tables and rows.
DB.Close;
```

File mode intentionally does not write on each Execute. Use Begin_Transaction
and Commit for an explicit save boundary before Close. Close discards an
uncommitted transaction, preserving earlier standalone changes. Finalization
releases resources but does not save pending writes; call Commit or Close
explicitly and handle I/O errors. Version 1 uses Ada's native stream
attributes and assumes the same compatible compiler/runtime and platform;
it is not a portable interchange format. Only one owner per file is
supported, and the .tmp/.bak sidecar names are reserved. There is no
power-loss durability guarantee.
The grammar is based on ODBC Minimum SQL Grammar but is not yet a complete
implementation of that standard. See [MEMORY_SQL.md](MEMORY_SQL.md) for
coverage and limits.

### Mock (Ada only)

The mock backend needs GNAT and GPRbuild but no native database development
libraries or server. Build and run its own tests in both assertion modes:

```sh
./build-mock.sh
./tests/run-mock.sh
```

The mock test executable is `bin/mock/test_mock`. The real SQL examples and
conformance tests are intentionally not built for Mock: it neither interprets
SQL nor stores actual database tables. Configure precise expectations, bind
values and provide scripted rows before calling application code.

```ada
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Mock; use NATDB.Mock;

procedure Example is
   DB : Mock_Type;
begin
   DB.Expect ("SELECT name", Columns => (1 => To_Unbounded_String ("name")));
   DB.Add_Row ((1 => To_Value ("Ada")));
   DB.Open;
   declare
      S : Statement_Type'Class := DB.Prepare ("SELECT name");
   begin
      S.Execute;
      if not S.Next or else Text_Type'(S.Get (1)) /= "Ada" then
         raise Program_Error with "Unexpected mock row";
      end if;
   end;
   DB.Close;
   DB.Verify;
end Example;
```

`Expect` scripts preparations in FIFO order, including connection-level
`Execute`. `Add_Row` appends to the last queued script. The typed mock-only
`To_Value` constructors and `Null_Value` are fixture helpers; they do not
change the common NATDB Set/Get interface. `Fail_Next` injects one-shot
failures, and `Verify` rejects unfulfilled expectations and unconsumed faults.

## Bulk data test

The optional common `tests/test_bulk.adb` stress test runs on SQLite, MySQL,
Oracle and Memory (RAM mode), not Mock. It is built with the normal project
but kept separate from the quick regression runners. Run it in both assertion
modes with:

```sh
./tests/run-bulk.sh sqlite
./tests/run-bulk.sh memory
./tests/run-bulk.sh mysql
./tests/run-bulk.sh oracle
```

MySQL and Oracle require the same disposable database and environment settings
as their regular test runners, including Oracle's explicit password. The test
creates and removes its own `natdb_bulk` table; an existing table with that
name is an error, not overwritten. Use a disposable schema and do not run
concurrent bulk tests against the same schema.

The default workload inserts 10,000 rows using a reused prepared statement,
reads and verifies all their values, updates 5,000 rows, deletes 2,500 rows,
checks the remaining 7,500 rows and rolls back an update of 1,000 rows.
It verifies the complete ordered result, values and counts after each write
and checks both the temporary and restored state for rollback. Checks remain
active with assertions disabled. Wall-clock elapsed times are reported using
`Ada.Real_Time`, including prepared statement lifecycle, bindings and commits
for write phases, and row iteration and value verification for read phases.
The rollback phase includes its update and verification before rollback.
The timings are diagnostic, not pass/fail performance thresholds or comparable
storage benchmarks (Memory and default SQLite are RAM-only; server settings
and client round trips vary). Memory now uses scoped container references
and validates INSERT before appending. UPDATE and DELETE stage only the
target row vector. Primary-key lookup is still linear, so a sequence of
inserts with a primary key may take considerably longer at larger row counts.

An optional row count of at least 20 scales the same workload:

```sh
./tests/run-bulk.sh memory 1000
./tests/run-bulk.sh sqlite 100000
```

## Example

```ada
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Connections; use NATDB.Connections;
with NATDB.Selected;

procedure Example is
   DB : NATDB.Selected.Database_Type;
begin
   DB.Open;
   DB.Execute ("CREATE TABLE natdb_hello (message VARCHAR(100))");
   DB.Execute ("INSERT INTO natdb_hello (message) VALUES ('Hello NATDB!')");

   declare
      Stmt : Statement_Type'Class :=
        DB.Prepare ("SELECT message FROM natdb_hello");
   begin
      Stmt.Execute;

      while Stmt.Next loop
         Put_Line (Text_Type'(Stmt.Get (1)));
      end loop;
   end; -- Automatic statement finalization.

   DB.Execute ("DROP TABLE natdb_hello");
   DB.Close;
end Example;
```

## Structure

```text
src/public/          Root package, public connection and driver aliases
src/backend/         Database-independent interface (spec only)
src/backend/sqlite/  Native SQLite driver and selected-package renaming
src/backend/mysql/   Native MySQL driver, C ABI adapter and selected renaming
src/backend/oracle/  Native Oracle OCI driver, adapter and selected renaming
src/backend/mock/    Pure Ada scripted test double
src/backend/memory/  Pure Ada relational SQL engine
examples/            Hello, CRUD and transactions
tests/               Shared database, string and Ada type tests; test scripts
tests/sqlite/        SQLite-specific regression tests
tests/mysql/         MySQL-specific regression tests and type schema
tests/oracle/        Oracle-specific regression tests and schema fixtures
tests/mock/          Ada-only type, expectation, fault and lifecycle tests
tests/memory/        Memory SQL, transaction and lifetime regression tests
natdb.gpr            GPR project
build-sqlite.sh      SQLite build
build-mysql.sh       MySQL build
build-oracle.sh      Oracle build
build-mock.sh        Mock build
build-memory.sh      Memory build
```

Statements use Ada limited class-wide return objects (build-in-place); no
statement access types or manual disposal are required.

See [DESIGN.md](DESIGN.md) for the execution, ownership and type contracts.
User-provided Linux GNAT/GPRbuild output on 2026-12-28 confirms that commit
`a29135c` compiled, bound and linked all nine programs and passed all six
automated tests and three examples in both assertion modes (enabled and
disabled). The shared string suite passed 22 cases, including SQL-like
input as bound data, and the shared Ada type suite passed nine rows covering
all typed Set/Get overloads. The SQLite-specific CRUD, transaction, type
(including embedded text NUL) and build-in-place/lifetime tests also passed.
A separate build and invocation of `test_ada_types` passed again. No compiler
warnings, errors or test failures appear in the supplied output. Other platforms were not verified by this SQLite run.

The shared string and type tests exercise UTF-8 round trips, empty values
versus NULL, bound buffer ownership, SQL-like input, exact decimal values,
UTC timestamps, binary values and all typed Set/Get overloads.
The shared type and string tests use driver-specific test-only schema
fixtures (`Test_Type_Schema`, `Test_String_Schema`) to keep the test logic
backend-independent. Oracle uses a CLOB comparison predicate.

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

After removal of the shared Core package (`4eed90c`), SQLite, Memory
(including persistence), Mock and MySQL/MariaDB passed the full regression
suites locally in both assertion modes. The user also confirmed a successful
full Oracle test run on their own system on 2026-12-28. This completes the
five-backend regression check for the Core removal; the Oracle server result
is user-reported. Oracle MySQL remains separately unverified.
