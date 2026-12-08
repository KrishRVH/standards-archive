# Fortran Standards

Copy these files into a modern Fortran project and run the tasks through
`mise`.

This strict baseline is for new free-form Fortran, not fixed-form legacy
maintenance. Relax a check only for a clear compiler, platform, or dependency
reason.

## Tooling

```sh
mise run fortran:standards
mise run fortran:fmt:check
mise run fortran:manifest
mise run fortran:lint
mise run fortran:test
mise run fortran:doc
mise run fortran:standards:check
```

The baseline pins `fpm`, GNU Fortran, Findent, fortls, FORD, and the Python
interpreter used for manifest validation through mise. `fpm.toml` disables
implicit typing and implicit external interfaces, uses free-form source, and
pins the test framework to an immutable Git revision because fpm does not
provide a project lockfile equivalent to Cargo or Composer.

The standards check verifies Findent formatting for Git-tracked and non-ignored
`.f90` and `.F90` sources, rejects wildcard and moving Git dependencies, rejects
fixed-form source extensions, builds and tests with GNU Fortran warnings
promoted to errors, parses each source file with the fortls debug parser, and
generates API documentation with FORD.

## Policy

- Prefer Fortran 2018-compatible code until a project deliberately requires
  newer compiler support.
- Use `implicit none`, `private` module defaults, explicit `public` exports, and
  `use, intrinsic :: iso_fortran_env` for portable kinds and units.
- Keep source in `src/`, applications in `app/`, tests in `test/`, and generated
  output in `build/`.
- Use `.f90` for ordinary free-form source and `.F90` only when preprocessing is
  intentional.
- Avoid fixed-form `.f`, `.for`, `.ftn`, and implicit-interface-era style in new
  code.
- Prefer small explicit modules over global state. Keep procedures pure or
  elemental when the contract is naturally side-effect-free.
- Give arithmetic APIs domains whose full range is representable. The sample
  `triangular` function widens its `int32` input before producing an `int64`
  result.
- Pin fpm Git dependencies by `tag` or `rev`; do not use wildcard registry
  versions or moving branches in reusable baselines.
- Put public API documentation in FORD comments near the symbol being
  documented, and keep `mise run fortran:doc` in the standards check.

## Copy Notes

Before using the template, replace `project_name` in `fpm.toml`, module names,
test names, and docs. Add project-specific compiler flags, preprocessors,
OpenMP/MPI metapackages, BLAS/LAPACK, or additional compilers to the copied
project rather than this shared baseline.
