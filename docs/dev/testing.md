# Testing & Isolated Docker Benchmark Guide (`docs/dev/testing.md`)

## 1. Deterministic Unit & Sandbox Suite (`tests/test_harness.nim`)

Verifies configuration locks, canonical path sandboxing (including `..` and prefix-collision attacks), structural `tree_search` symbol ranking, Ollama `tool_calls` JSON wire formatting, and stateful Python REPL persistence/recovery:

```bash
nim c --threads:on -d:ssl --path:src -r tests/test_harness.nim
```

## 2. Local Tool Smoke Verification (`selftest`)

Starts the bundled standalone Python REPL, launches `chromedriver` + headless `chrome` via W3C WebDriver against an inline `data:text/html` V8 script, verifies `readonly_dir_search` traversal blocking, and runs `tree_search`:

```bash
./bin/nim_harnes selftest
```

## 3. Isolated Docker End-to-End Benchmark Suite (`gemma4:e4b`)

Builds the non-root Debian Bookworm Slim image (`UID 10001`), provisions standalone Python 3.12 + Chrome-for-Testing via `scripts/provision_runtimes.nims`, runs `tests/test_harness.nim` and `nim_harnes selftest` during image build, and executes all 6 live `gemma4:e4b` benchmark tasks against `http://192.168.0.116:11434`:

```bash
docker build -t nim-harnes:mvp .
docker run --rm --shm-size=512m -v "${PWD}/uat:/app/uat" nim-harnes:mvp benchmark --output-dir:/app/uat
```

### Tracked Output Artifacts (`uat/`)
- `uat/logs/benchmark_results.json` — Raw per-turn/per-tool telemetry, token counts, decode throughput (`tok/s`), and final answers.
- `uat/reports/gemma4_e4b_benchmark_report.md` — Human-readable scorecard and execution trace report.
