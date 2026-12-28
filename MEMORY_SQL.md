# NATDB Memory SQL

## Scope

`NATDB.Backend.Memory` is a planned relational in-memory SQL engine written entirely in Ada 2012, without external database libraries. It implements the existing NATDB backend contract; it is not a replacement for the scripted Mock backend.

## Grammar baseline

The reference is Microsoft's [ODBC SQL Minimum Grammar](https://learn.microsoft.com/en-us/sql/odbc/reference/appendixes/sql-minimum-grammar), a subset of SQL-92 Entry Level. Only the SQL grammar is adopted, not the ODBC API. Full minimum-grammar conformance is a target, not a claim of existing implementation. The common NATDB API does not impose this dialect on other backends.

## Initial implementation scope

- `CREATE TABLE`, `DROP TABLE`
- `INSERT INTO ... VALUES ...` (optional column list)
- `SELECT` with explicit columns or `*`, initially from one table
- `UPDATE ... SET ...`, `DELETE FROM ...`
- `WHERE` with comparisons, `AND`, `OR`, `NOT`, parentheses and `IS [NOT] NULL`
- Positional `?` parameters, bound as typed values, never substituted into SQL text
- One statement per Prepare; SQL keywords and unquoted identifiers are case-insensitive
- Single-quoted strings with doubled quote escaping; quoted identifiers and SQL comments must not introduce parameter markers

The remaining productions of the reference grammar will be tracked separately and implemented before claiming conformance. Unsupported syntax must be rejected explicitly.

## Native type extensions

| NATDB type | Proposed Memory SQL declaration |
| --- | --- |
| Integer_Type | INTEGER / BIGINT |
| Float_Type | DOUBLE PRECISION |
| Decimal_Type | DECIMAL(18,8) |
| Text_Type | CHAR / VARCHAR |
| Boolean_Type | BOOLEAN |
| Time_Type | TIMESTAMP |
| Binary_Type | BLOB |

These mappings are Memory-specific extensions or restrictions where they differ from the reference grammar. Decimal values must remain exact; no intermediate binary floating-point conversion. SQL NULL is separate from all seven types, including empty text and binary values. Predicates use SQL three-valued logic.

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

Use a lexer, recursive-descent parser, typed storage and executor. Prefer Ada standard-library containers and keep implementation details private to the Memory backend. The exact internal package split is not prescribed.

## Deferred features

Implement the remaining ODBC minimum grammar before extending the dialect further. Constraints (including primary and foreign keys), joins, aggregation, subqueries, indexes, views and triggers are not initial milestones. This list describes development scope, not the formal boundary of the reference grammar.

## Verification

Run shared backend conformance tests with Memory-specific schema fixtures and add real SQL execution, parser rejection, parameter, NULL, type, transaction and lifetime tests in both assertion modes. Track grammar coverage against the reference before claiming compliance.

Status: design specification only; implementation and tests pending.
