# NATDB architecture

## Principles

- Ada 2012, limited interfaces and native Ada types.
- The backend contract lives in `src/backend/natdb-backend.ads`.
- Drivers adapt to NATDB, not the other way around. Native imports stay inside
  the concrete backend body; no C types in the common API.
- Connection and statement are independent objects. A connection can prepare
  multiple statements; do not share handles across tasks without synchronization.
- The concrete driver owns opening parameters, since filename, host, user,
  authentication and connection properties vary.
- Parameters and result columns are 1-based. Overloaded Set/Get use the native
  Ada types directly; SQL NULL is Set_Null/Is_Null, not an additional type.
- No universal SQL dialect, schema generator or additional type enum.

## Statement lifecycle

Prepare returns a newly allocated Statement_Access owned by the caller.
It must be released exactly once, including on exceptions. Release calls
Close, frees the Ada object and sets the owning access to null; aliases are
invalid thereafter. Close releases native statement resources and is
idempotent. Explicitly close or release all statements before closing a
connection; a connection must outlive its statements. Connection_Access is
non-owning unless a concrete backend documents another ownership contract.

Prepare accepts one SQL command. Set all parameters, including explicit NULL,
before Execute. Execute starts the statement and completes statements with no
result rows; Next exposes the first and subsequent rows. Get and Is_Null are
valid only after Next returns True. Next returns False at end, including for
writes, and remains False until Reset. Reset clears bindings, result state
and affected-row counts; all parameters must be set again. Close/Release are
valid after errors. Get rejects NULL and incompatible types. Overloaded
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
| Real_Type | REAL | native double precision, not exact decimals |
| Decimal_Type | TEXT | use **TEXT affinity** explicitly (18 digits, 8 fractional); exact values, not SQL numeric arithmetic |
| Boolean | INTEGER | only 0 and 1 |
| Text_Type | TEXT | UTF-8 bytes with explicit length, including NUL |
| Timestamp_Type | TEXT | UTC ISO-like date/time with fractional seconds, Ada.Calendar range/precision |
| Binary_Type | BLOB | empty blob distinct from NULL |
| NULL | NULL | explicit Set_Null |

SQLite's NUMERIC or REAL affinity can convert decimal text to binary float;
use TEXT columns for exact decimal values. Decimal retrieval rejects REAL
and excess nonzero fractional digits, and accepts integer values in range.
SQL sorting/arithmetic on decimal text may differ from decimal arithmetic.
Get(Real_Type) also permits integer storage. Date/time mapping intentionally
uses the single Ada.Calendar.Time type; no custom civil-date records.

SQLite starts transactions with BEGIN and uses foreign keys and a 5-second
busy timeout. The native close fails while prepared native statements remain.
Connection finalization uses sqlite3_close_v2 for safe deferred native
cleanup, but applications must still release statements before connection
scope exit. No implicit freeing of application-owned access aliases.

SQLite accepts its own native placeholders (examples use ?); other drivers
must document their supported placeholder syntax until NATDB specifies a
portable placeholder grammar. SQL syntax and capabilities vary by database.

## Verification

The initial driver, examples and tests are included, but a GNAT build and
execution of both assertion modes are required before marking 0.1.0 verified.
