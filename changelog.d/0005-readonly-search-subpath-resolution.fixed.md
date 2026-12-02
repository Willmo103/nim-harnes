### Fixed
- **Whitelisted Relative Basename Resolution in `readonly_dir_search` (`src/harness/tools/readonly_search.nim`)**:
  - **Symptom**: In live benchmark `B05_multitool_live_synthesis`, `gemma4:e4b` invoked `readonly_dir_search(action="read_file", path="digest_protocol.md")` without the nested `spec/` prefix, causing top-level relative path resolution to return `IOError: File does not exist` on `/allowed_deep/digest_protocol.md`.
  - **Root Cause**: `resolveWhitelistedPath` only prepended each `allowedReadRoots[i]` directly to relative paths rather than searching subdirectories when a unique filename inside the whitelist was requested.
  - **Resolution**: Added unique subpath/basename lookup across `collectWhitelistedFiles` inside `read_file` when a non-absolute path is not at the root top level (raising an explicit ambiguity error if >1 file matches, and still validating through `resolveWhitelistedPath`), covered by a new unit assertion in `tests/test_harness.nim`.
