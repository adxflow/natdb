# NATDB — Native Ada Database Toolkit

A lightweight, database-independent Ada toolkit providing a unified, type-safe,
object-oriented SQL interface with native database backends.

NATDB is independent of [NAT](https://github.com/adxflow/nat) and IMO. Its
backend contract is defined in Ada, not by a particular database's C API.

## Status

Initial development version **0.1.0**. SQLite is the first implemented backend.
PostgreSQL, MariaDB, MySQL, Firebird, DuckDB, Oracle and ODBC are possible future
backends, not implementations present in this repository.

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
`natdb.gpr`. SQLite is the default and currently the only available backend.
Each driver provides its own `NATDB.Backend.Selected` library-unit package
renaming and the common concrete type `Database_Type`. Only the selected
driver's source directory and linker settings are included. There is no
runtime driver selection. The examples and `test_database.adb` use the
same selected package, basic SQL and 1-based positional `?` parameters.

Examples create and drop their own `natdb_...` tables. Run them on a
disposable database; SQLite opens an in-memory database by default.

## Example

```ada
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.Selected;

procedure Example is
   DB : Selected.Database_Type;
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
src/public/          Root package
src/core/            Shared internal helpers
src/backend/         Database-independent interface (spec only)
src/backend/sqlite/  Native SQLite driver and selected-package renaming
examples/            Hello, CRUD and transactions
tests/               Shared database, string and Ada type tests; test scripts
tests/sqlite/        SQLite-specific regression tests
natdb.gpr            GPR project
build-sqlite.sh      SQLite build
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
warnings, errors or test failures appear in the supplied output. Other
backends and platforms remain unverified.

The shared string and type tests exercise UTF-8 round trips, empty values
versus NULL, bound buffer ownership, SQL-like input, exact decimal values,
UTC timestamps, binary values and all typed Set/Get overloads.
The shared type test uses driver-specific test-only DDL (`Test_Type_Schema`)
while its test logic and prepared statements are database-independent.
