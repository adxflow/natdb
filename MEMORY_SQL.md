# NATDB Memory SQL

## Scope

`NATDB.Backend.Memory` is a relational in-memory SQL engine written entirely in Ada 2012, without external database libraries. It implements the existing NATDB backend contract; it is not a replacement for the scripted Mock backend.

## Grammar baseline

The reference is Microsoft's [ODBC SQL Minimum Grammar](https://learn.microsoft.com/en-us/sql/odbc/reference/appendixes/sql-minimum-grammar), a subset of SQL-92 Entry Level. Only the SQL grammar is adopted, not the ODBC API. Full minimum-grammar conformance is a target, not a claim of existing implementation. The common NATDB API does not impose this dialect on other backends.

## Implemented SQL subset

- `CREATE TABLE`, `DROP TABLE`; inline single-column `PRIMARY KEY` and `NOT NULL`
- `INSERT INTO ... VALUES ...` (optional column list)
- `SELECT` with explicit columns, literal/parameter projections or `*`, from one table
- `AS` column aliases, `DISTINCT`, standalone `COUNT(*)`, and `ORDER BY` source columns with `ASC` / `DESC`
- `UPDATE ... SET ...` (literal, parameter or original column value), `DELETE FROM ...`
- `WHERE` with comparisons, `AND`, `OR`, `NOT`, parentheses and `IS [NOT] NULL`
- Positional `?` parameters, bound as typed values, never substituted into SQL text
- One statement per Prepare (optional final semicolon); SQL keywords and unquoted identifiers are case-insensitive
- Single-quoted strings with doubled quote escaping; quoted identifiers and SQL comments must not introduce parameter markers

The remaining productions of the reference grammar will be tracked separately and implemented before claiming conformance. Unsupported syntax must be rejected explicitly.

The implemented comparison operators are `=`, `<>`, `<`, `<=`, `>`, `>=`.
NOT binds more tightly than AND, which binds more tightly than OR.
Predicate nesting is limited to 128 levels. Unquoted names are folded to
uppercase; double-quoted names retain exact spelling. ORDER BY accepts
source column names, not aliases or expressions; NULL sorts last in ASC
and first in DESC. Text ordering is bytewise, not locale-aware.

## Native type extensions

| NATDB type | Memory SQL declaration |
| --- | --- |
| Integer_Type | INTEGER / BIGINT |
| Float_Type | DOUBLE PRECISION / REAL / FLOAT |
| Decimal_Type | DECIMAL(18,8) / NUMERIC(18,8) |
| Text_Type | CHAR(n) / VARCHAR(n) |
| Boolean_Type | BOOLEAN |
| Time_Type | TIMESTAMP |
| Binary_Type | BLOB |

These mappings are Memory-specific extensions or restrictions where they differ
from the reference grammar. Decimal storage, binding, literals without an
exponent, and decimal/integer comparisons are exact. Scale beyond eight
nonzero fractional digits is rejected. Exponent notation denotes Float_Type;
mixed decimal/float comparisons are rejected rather than rounded. Assignment
to a FLOAT column explicitly selects floating-point representation and may
round. Integer 0/1 can be assigned to Boolean. Timestamp and binary values
are supplied through typed parameters (no corresponding SQL literal syntax
yet). CHAR(n) and VARCHAR(n) limit UTF-8 bytes and do not pad text. SQL NULL
is separate from all seven types, including empty text and binary values.
Predicates use SQL three-valued logic; only TRUE selects a row.

## Example

```sql
CREATE TABLE Person (Id INTEGER, Name VARCHAR(100));
INSERT INTO Person (Id, Name) VALUES (?, ?);
SELECT * FROM Person WHERE Id = ?;
UPDATE Person SET Name = ? WHERE Id = ?;
DELETE FROM Person WHERE Id = ?;
DROP TABLE Person;
```

Each example command is prepared or executed separately.

## Backend contract

Preserve the existing connection and statement lifecycle, class-wide build-in-place Prepare, 1-based parameters and columns, typed Set/Get, Set_Null/Is_Null, Reset, metadata and affected-row semantics. Implement connection-wide non-nested transactions through Begin_Transaction, Commit and Rollback, with actual rollback of data. Closing a connection discards its in-memory state; in explicit file mode
it first saves dirty standalone changes and discards any active transaction. Failed statements must not leave partial changes.

## Implementation approach

The private children Lexer, Parser, Values, Storage and Executor implement
the tokenizer, recursive-descent parser, typed values, table schemas/rows
and execution. Prepared statements own their parsed command and bound
values. Parameterless Open creates an independent empty database. A protected
connection-state map uses non-reused identifiers rather than pointers to
connection objects; finalization invalidates surviving statements.

Rows, tables and results use Ada standard-library containers. Scoped
Reference and Constant_Reference accesses avoid copying entire tables and
rows during lookup and comparison. INSERT validates a new row before
appending it. UPDATE and DELETE stage only the affected table's row vector
and publish on success; DDL stages the catalog. Transactions use an
independent snapshot including table definitions. SELECT sorts row indices
and materializes detached results. Scans are linear, primary-key validation
on INSERT is linear in existing rows (no index yet), and key-changing
multi-row UPDATE and DISTINCT may be quadratic. Non-key updates do not
recheck uniqueness. The shared protected map serializes execution;
concurrent use of the same statement is not supported. No external database or C code is required. File access is
optional and occurs only on opening a file-backed database, Commit or Close.

## Minimal file persistence (V1)

`Open (Filename)` loads an existing snapshot or starts an empty database
that is written on explicit Commit or Close. A new private child
`NATDB.Backend.Memory.Persistence` reads/writes tables using
`Ada.Streams.Stream_IO` and the native `Table_Vectors.Vector'Input/Output`
attributes. Files begin with `NATDB-MEM-001` and end with
`NATDB-END-001`. The loader checks the header, end marker, schema, value
types, row widths and basic constraints. A bad or truncated database is
rejected. Only trusted local files are supported; there is no checksum
and the native encoding is not guaranteed compatible across compilers,
runtimes or architectures.

Writes outside a transaction change RAM until Close or a later explicit
transaction Commit. Writes inside a transaction save on Commit; Rollback
restores the original dirty flag and tables. Close with an active
transaction saves only the earlier standalone changes, discarding the
uncommitted transaction. A clean Close does not rewrite a file. File-mode
Finalization releases resources without saving. Always explicitly Commit
or Close to persist and handle storage errors; a program crash can lose
unsaved changes.

Save first writes and closes Filename.tmp, then moves the existing
Filename to Filename.bak and publishes the temporary file. The previous
snapshot is retained in .bak. A failed publication is recoverable from the
backup when the primary is missing; valid primary files take precedence,
and corrupt primary files are not silently replaced. If only a temporary
file remains after an interrupted first save, Open rejects it for manual
inspection. The .tmp and .bak paths are reserved and should not be used
for another file. Full snapshots are rewritten for dirty saves. No
filesystem power-loss guarantees, cross-process locks or page cache are
provided. One open connection per normalized filename is enforced within
this process; accessing the same file concurrently via other processes or
aliases is unsupported.

## Deferred features

Implement the remaining ODBC minimum grammar before claiming conformance.
Foreign keys, composite keys, defaults, further constraints, joins, arithmetic
expressions, other aggregate functions, GROUP BY, HAVING, subqueries,
indexes, views, triggers, ALTER TABLE, SQL transaction commands, page-based
storage, portable file encoding and WAL are deferred. This list describes development scope, not the formal boundary of the reference grammar.

## Verification

Build and run with GNAT and GPRbuild:

```sh
./build-memory.sh
./tests/run-memory.sh
```

The runner rebuilds and runs the shared database, string (22 cases) and Ada
type (nine rows) tests, the Memory-specific SQL/atomicity/lifetime test,
the file persistence regression with cross-process reopen and the three
existing examples in both assertion modes. Track remaining grammar
coverage against the reference before claiming compliance.

Status: initial working implementation, not full ODBC Minimum Grammar conformance.

Local GNAT 14.2.0/GPRbuild: all five test programs, the separate cross-process
reopen and three examples passed in both assertion modes.
