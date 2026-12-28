# NATDB — contributor guide

Repository: adxflow/natdb. Project: Native Ada Database Toolkit.
Initial development milestone: 0.1.0, SQLite backend.

## Architecture rules

- Preserve the small database-independent native Ada interface agreed in
  natdb-backend.ads. Use Ada 2012, limited interfaces and overloaded Set/Get.
- Keep Connection and Statement separate, and use 1-based indices.
- Use the existing native Ada decimal fixed point and Ada.Calendar.Time.
  Do not introduce Big_Integer decimal wrappers, custom date/time records,
  type enumerations, variant records or public Generics without agreement.
- Keep native C imports in concrete backend bodies.
- Select the backend at compile time via NATDB_BACKEND in natdb.gpr. Each
  driver provides a spec-only NATDB.Backend.Selected package renaming, a
  Database_Type and a default Open. No runtime backend selection.
- Examples and shared tests use Selected.Database_Type and elementary,
  portable SQL with positional ? parameters; native regression tests may
  reference a specific driver.
- Keep natdb-backend.ads spec-only. Prepare returns Statement_Type'Class via
  build-in-place. Concrete statements are limited controlled objects; their
  finalization closes native resources. Close remains optional early cleanup.
  No statement access types, explicit disposal or unchecked deallocation.
  Test normal scope exit, exception unwinding and failed construction.
- Do not silently lose exact decimal values or conflate NULL and empty values.
- Preserve exact UTF-8 parameter bytes and own bound buffers. Never substitute
  bound data into raw SQL or rewrite markers inside quoted literals/comments.
  Keep string/parameter safety regressions in the shared test suite.
- Preserve the documented lifecycle, type and transaction contracts in DESIGN.md.
- Add a small backend-independent example and regression tests for new behavior.
- Keep build scripts and the project file in the NAT style. Do not claim a
  backend or test is supported/verified before implementation and execution.

## Verification

```sh
./build-sqlite.sh
./tests/run.sh
```

Run examples and both assertion modes, distinguish executed tests from
pending native tests, update documentation, and commit the agreed changes.
User-provided Linux test output on 2026-12-28 confirms that commit `66b3011`
compiled, bound and linked all seven programs and passed all four automated
tests and all three examples in both assertion modes (enabled and disabled).
No compiler warnings, errors or test failures appear in the supplied output.
The SQLite backend and shared build-in-place conformance tests for 0.1.0 are
verified by this run; other database backends and platforms remain unverified.

The extended shared string safety suite (`test_strings`, 22 cases) and four
additional SQLite NUL-byte cases have been added. Its SQL fixtures were
checked against SQLite locally; compilation and execution of the expanded
Ada suite in both assertion modes are pending.
