### Fixed
- **NimScript VM 10M Loop Ceiling on GitHub Release JSON (`scripts/provision_runtimes.nims`)**:
  - **Symptom**: Running `nim e scripts/provision_runtimes.nims` inside `Dockerfile` failed with `Error: interpretation requires too many iterations; compile with --maxLoopIterationsVM:number (current value: 10000000)` inside `std/parsejson`.
  - **Root Cause**: `api.github.com/repos/astral-sh/python-build-standalone/releases/latest` returns a ~1.5 MB JSON payload listing >450 cross-architecture release assets, exceeding Nim's default compile-time VM instruction counter when lexed byte-by-byte in `parseJson`.
  - **Resolution**: Switched `scripts/provision_runtimes.nims` to Astral's official 230-byte `latest-release.json` pointer plus plain-text `SHA256SUMS` line scan (also avoiding GitHub unauthenticated API rate limits) and raised `--maxLoopIterationsVM:100000000` in `Dockerfile` and `nimble provision`.
