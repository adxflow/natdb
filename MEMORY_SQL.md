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

Preserve the existing connection and statement lifecycle, class-wide build-in-place Prepare, 1-based parameters and columns, typed Set/Get, Set_Null/Is_Null, Reset, metadata and affected-row semantics. Implement connection-wide non-nested transactions through Begin_Transaction, Commit and Rollback, with actual rollback of data. Closing a connection discards its in-memory database. Failed statements must not leave partial changes.

## Implementation approach

The private children Lexer, Parser, Values, Storage and Executor implement
the tokenizer, recursive-descent parser, typed values, table schemas/rows
and execution. Prepared statements own their parsed command and bound
values. Each Open creates an independent empty database. A protected
connection-state map uses non-reused identifiers rather than pointers to
connection objects; finalization invalidates surviving statements.

Rows, tables and results use Ada standard-library containers. Writes are
evaluated against a candidate copy and published only after success;
transactions use an independent snapshot including table definitions.
SELECT materializes detached results. This favors simplicity and atomicity
over scale: scans are linear, key validation for a multi-row update and
DISTINCT may be quadratic, and writes copy the database. The shared protected
map serializes execution; concurrent use of the same statement is not
supported. No external database, C code, filesystem or durable storage is
required.

## Deferred features

Implement the remaining ODBC minimum grammar before claiming conformance.
Foreign keys, composite keys, defaults, further constraints, joins, arithmetic
expressions, other aggregate functions, GROUP BY, HAVING, subqueries,
indexes, views, triggers, ALTER TABLE, SQL transaction commands and file
persistence are deferred. This list describes development scope, not the formal boundary of the reference grammar.

## Verification

Build and run with GNAT and GPRbuild:

```sh
./build-memory.sh
./tests/run-memory.sh
```

The runner rebuilds and runs the shared database, string (22 cases) and Ada
type (nine rows) tests, the Memory-specific SQL/atomicity/lifetime test and
the three existing examples in both assertion modes. Track remaining grammar
coverage against the reference before claiming compliance.

Status: initial working implementation, not full ODBC Minimum Grammar conformance. The Linux x86_64 GNAT 14.2.0/GPRbuild runner passed all four tests and three examples in both assertion modes.
