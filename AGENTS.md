# NATDB — contributor guide

Repository: adxflow/natdb. Project: Native Ada Database Toolkit.
Initial development milestone: 0.1.0, verified SQLite reference, Mock and MySQL backend against MariaDB; Oracle MySQL server verification pending; Oracle Database OCI verified against Oracle AI Database 26ai Free; initial Ada-native Memory SQL engine implemented.

## Architecture rules

- Preserve the small database-independent native Ada interface agreed in
  natdb-backend.ads. Use Ada 2012, limited interfaces and overloaded Set/Get.
- Keep Connection and Statement separate, and use 1-based indices.
- Use Integer_Type, Float_Type, Text_Type, Time_Type, Binary_Type,
  Boolean_Type and Decimal_Type for bound data and result values.
  Boolean_Type is a subtype of Ada Boolean; status flags and predicates
  remain ordinary Boolean.
- Use the existing native Ada decimal fixed point and Ada.Calendar.Time.
  Do not introduce Big_Integer decimal wrappers, custom date/time records,
  type enumerations, variant records or public Generics without agreement.
- Keep native C imports in concrete backend bodies. A backend-local C ABI
  adapter may use installed native headers for layout-sensitive structures
  (e.g. MYSQL_BIND); never expose that adapter through the common API.
- Select the backend at compile time via NATDB_BACKEND in natdb.gpr. Each
  driver provides a spec-only NATDB.Backend.Selected package renaming, a
  Database_Type and an overriding parameterless Open. Test the abstract
  Open/Is_Open/Close lifecycle with class-wide dispatch. Explicit opening
  options remain backend-specific. No runtime backend selection.
- Public package renamings under src/public expose the original backend
  declarations unchanged: NATDB.Connections, NATDB.Selected, NATDB.SQLite,
  NATDB.MySQL, NATDB.Oracle, NATDB.Memory and NATDB.Mock. Keep old backend
  names source-compatible. Include only the selected driver alias in the GPR
  build. Do not introduce wrappers, additional handles or runtime dispatch.
- Examples and shared tests use NATDB.Selected.Database_Type and the
  NATDB.Connections contract and elementary,
  portable SQL with positional ? parameters; native regression tests may
  reference a specific driver. Use a test-only backend-specific schema
  fixtures when shared tests require native column mappings or CLOB SQL
  predicates. Empty Oracle text requires CLOB, not VARCHAR2; keep the
  empty vs NULL limitation explicit and do not invent sentinel values.
- Keep concrete backend implementations independent. No common implementation
  layer or utility packages between drivers; SQL validation is backend-local.
- Keep natdb-backend.ads spec-only. Prepare returns Statement_Type'Class via
  build-in-place. Concrete statements are limited controlled objects; their
  finalization closes native resources. Close remains optional early cleanup.
  No statement access types, explicit disposal or unchecked deallocation.
  Test normal scope exit, exception unwinding and failed construction.
- Do not silently lose exact decimal values or conflate NULL and empty values.
- Preserve exact UTF-8 parameter bytes and own bound buffers. Never substitute
  bound data into raw SQL or rewrite markers inside quoted literals/comments.
  Keep string/parameter safety regressions in the shared test suite.
- Keep Mock a pure Ada test double with scripted expectations and fault
  injection. Its private fixture values are not a common data type API.
  Do not implement a SQL parser or run real SQL conformance tests against Mock.
- Keep Memory a separate pure Ada SQL engine; follow MEMORY_SQL.md for
  grammar coverage. Its private discriminated values are not a common API.
  Preserve exact decimal storage, typed parameters, atomic writes and
  transactional rollback including DDL. Prefer scoped Ada container Reference
  and Constant_Reference accesses to deep copies and raw access types; validate
  INSERT before append and stage UPDATE/DELETE row vectors before publication.
  Keep result snapshots detached and never retain a container reference across
  a structural modification of that container. Keep file persistence in the private
  Persistence child package and all file I/O outside protected actions.
  File-mode Execute buffers in RAM; Commit and explicit Close save dirty
  state. Preserve the previous file and transaction on save failure.
  Finalization releases resources without implicit writes.
- Preserve the documented lifecycle, type and transaction contracts in DESIGN.md.
- Add a small backend-independent example and regression tests for new behavior.
- Keep the optional shared bulk test separate from the quick regression suite.
  Verify rows, values, affected-row counts and rollback in both assertion modes;
  report timings without performance thresholds. Exclude Mock.
- Keep build scripts and the project file in the NAT style. Do not claim a
  backend or test is supported/verified before implementation and execution.

## Verification

```sh
./build-sqlite.sh
./tests/run.sh
# With a disposable configured MySQL schema:
./build-mysql.sh
./tests/run-mysql.sh
# With a disposable configured Oracle schema and OCI SDK:
./build-oracle.sh
./tests/run-oracle.sh
# Ada-only scripted test double:
./build-mock.sh
./tests/run-mock.sh
# Ada-only SQL engine:
./build-memory.sh
./tests/run-memory.sh
# Optional shared bulk test (10,000 rows by default, both assertion modes):
./tests/run-bulk.sh sqlite
./tests/run-bulk.sh memory
./tests/run-bulk.sh mysql
./tests/run-bulk.sh oracle
```

Run examples and both assertion modes, distinguish executed tests from
pending native tests, update documentation, and commit the agreed changes.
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

User-provided Linux GNAT/GPRbuild output on 2026-12-28 confirms that commit
`8648fe0` built the OCI adapter against the Oracle Instant Client SDK and
passed the Oracle SQL marker tests, all four Ada test programs and three
examples in both assertion modes against Oracle AI Database 26ai Free
(23.26.4.0.0). This includes 22 string/parameter cases, nine typed round-trip
rows, native types, transactions and lifetime tests. No compiler warnings or
test failures appear in the supplied output. Oracle MySQL server verification
is still a separate pending item.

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

User-provided Linux GNAT/GPRbuild output for commit `891c533` confirms all
four Memory tests and three examples passed in both assertion modes on
2026-12-28. This compiler reported an unused Stream_Element_Offset use-type
clause; the redundant clause was removed without changing behavior.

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

The shared Core package was removed; each concrete backend validates SQL
locally, with regressions for empty and NUL-containing SQL in Execute and
Prepare (and Expect for Mock). The public interface is unchanged.
GNAT 14.2.0/GPRbuild on Linux x86_64 passed the complete SQLite, Memory,
Mock and MySQL/MariaDB 11.8.9 suites in both assertion modes, including
the new regressions. The Oracle Ada backend body and shared conformance
test compiled in both assertion modes, and the Oracle C marker test passed.
The OCI adapter and Oracle server suite were not rerun in this environment.

The user subsequently reported on 2026-12-28 that the full local Oracle
test suite also passed after pulling the Core removal (`4eed90c`). The Oracle
server result is user-confirmed; no fresh Oracle server log was supplied.
All five NATDB backends have therefore passed the regression suites after
this change (MySQL verified against MariaDB).

The optional shared bulk test (`tests/test_bulk.adb`, `tests/run-bulk.sh`)
uses a reused prepared INSERT, commits the write phases, verifies each
ordered row and affected-row count, and checks rollback restores the
original values. It intentionally does not enforce timing thresholds.
For the 10,000-row workload, the local assertion-enabled Memory run took
81.37 s to insert and commit, 0.13 s to read and verify all rows, and
16.75 s to update and commit 5,000 rows. This exposes the current cost
of full-table candidate copying and linear/quadratic primary-key validation.
These are diagnostic measurements of the unoptimized debug build, not a
general database performance comparison.
GNAT 14.2.0/GPRbuild on Linux x86_64 passed the 10,000-row bulk test
against SQLite, Memory and MariaDB 11.8.9 in both assertion modes.
The normal SQLite, Memory, Mock and MySQL/MariaDB suites also passed in
both modes. The Oracle Ada backend and bulk test compiled in both modes,
and its C marker test passed; the new Oracle server bulk run is pending.

The Memory container-reference optimization retained the existing vectors,
native stream format and public backend API. INSERT validates before append,
non-key UPDATE skips unnecessary uniqueness scans, UPDATE/DELETE stage only
the target row vector, and SELECT orders indices while materializing owned
result values. Transaction snapshots and DDL staging remain unchanged.
The new Memory regressions cover a late DELETE predicate failure, text-key
collisions and successful key changes, simultaneous assignments, failed
inserts inside a transaction, rollback and a detached SELECT across DROP.
GNAT 14.2.0/GPRbuild on Linux x86_64 passed the full Memory suite and
10,000-row bulk run with assertions both enabled and disabled. The enabled
run measured INSERT + COMMIT 6.529 s, SELECT + VERIFY 0.107 s,
UPDATE + COMMIT 0.0122 s, DELETE + COMMIT 0.0122 s, and the 1,000-row
UPDATE + VERIFY + ROLLBACK 0.0750 s, versus the previous 81.368 s INSERT,
16.749 s UPDATE and 9.739 s rollback scenario. These are individual local
debug-build runs, not controlled throughput benchmarks. The prior version's
persistence writer and new reader, and new writer and prior reader, passed
the native V1 cross-process checks on the same toolchain. SQLite, Mock and
MySQL/MariaDB 11.8.9 passed the full normal suites in both assertion modes;
Oracle Ada code compiled in both modes and its C marker test passed, but the
Oracle server was not rerun. No persistent primary-key index was introduced;
individual INSERT key validation is still linear in table size.
