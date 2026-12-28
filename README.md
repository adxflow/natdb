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
./build-sqlite.sh
./tests/run.sh
./bin/hello
./bin/crud
./bin/transactions
```

The test script runs with assertions both enabled and disabled, like NAT.

## Example

```ada
with Ada.Text_IO; use Ada.Text_IO;
with NATDB.Backend; use NATDB.Backend;
with NATDB.Backend.SQLite;

procedure Example is
   DB   : SQLite.SQLite_Type;
   Stmt : Statement_Access;
begin
   DB.Open;
   Stmt := DB.Prepare ("SELECT ?");
   Stmt.Set (1, "Hello NATDB!");
   Stmt.Execute;

   while Stmt.Next loop
      Put_Line (Text_Type'(Stmt.Get (1)));
   end loop;

   Release (Stmt);
   DB.Close;
exception
   when others =>
      Release (Stmt);
      raise;
end Example;
```

## Structure

```text
src/public/          Root package
src/core/            Shared internal helpers
src/backend/         Database-independent interface and ownership
src/backend/sqlite/  Native SQLite driver (direct C imports)
examples/            Hello, CRUD and transactions
tests/               Type, CRUD, transaction and lifetime tests
natdb.gpr            GPR project
build-sqlite.sh      SQLite build
```

See [DESIGN.md](DESIGN.md) for the execution, ownership and type contracts.
Compilation and test execution are pending on a GNAT/GPRbuild environment.
