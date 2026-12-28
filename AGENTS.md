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
- Release owns disposal of dynamically prepared statements; Close releases
  native resources. Keep explicit ownership and exception paths tested.
- Do not silently lose exact decimal values or conflate NULL and empty values.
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
The initial editing environment lacks GNAT/GPRbuild; native verification is
pending.
