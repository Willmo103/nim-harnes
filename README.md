# `nim_harnes` — Nim Ollama LLM Agent & Live-Tool Benchmark Harness (`gemma4:e4b`)

`nim_harnes` is a pure-Nim (`>= 2.4.2`, zero external Nimble dependencies) LLM agent and benchmarking harness engineered for **Ollama** (`http://192.168.0.116:11434`) and locked exclusively to **`gemma4:e4b`**.

It equips `gemma4:e4b` with four deterministic live coding tools inside an isolated, non-root Linux Docker container—provisioning **standalone relocatable CPython** and **version-matched Google Chrome for Testing + ChromeDriver** via a pure NimScript bundler ([`scripts/provision_runtimes.nims`](scripts/provision_runtimes.nims)) that wires the resolved binary paths directly into the compiled Nim executable at compile time.

---

## 1. Key Capabilities & Engineering Design

| Capability | Implementation Module | Technical Highlights |
| :--- | :--- | :--- |
| **Hard-Coded Ollama Lock** | [`src/harness/config.nim`](src/harness/config.nim), [`src/harness/ollama_client.nim`](src/harness/ollama_client.nim) | Compile-time constants `OllamaHostUrl = "http://192.168.0.116:11434"` and `LockedModelName = "gemma4:e4b"` guarded on every call by `validateHarnessConfig`. |
| **NimScript Standalone Runtime Packaging** | [`scripts/provision_runtimes.nims`](scripts/provision_runtimes.nims) | Downloads relocatable `astral-sh/python-build-standalone` (`cpython-3.12.16`) + `Chrome for Testing` (`chrome` + `chromedriver` `158.0.8127.91`) into `.runtimes/` and generates `src/nim.cfg` `-d:bundled*Bin=...` `{.strdefine.}` constants. |
| **Stateful Python REPL (`python_repl`)** | [`src/harness/tools/python_repl.nim`](src/harness/tools/python_repl.nim) | Persistent `python3 -I -u` worker communicating over Base64-framed stdin/stdout JSON lines. Retains variables/imports across turns, auto-evaluates trailing AST expressions (`ast.Expr`), and survives user exceptions (`ZeroDivisionError`, `ImportError`). |
| **Native W3C WebDriver Browser (`chrome_browser`)** | [`src/harness/tools/chrome_browser.nim`](src/harness/tools/chrome_browser.nim) | Pure-Nim HTTP client speaking W3C WebDriver protocol (`POST /session`, `/url`, `/execute/sync`, `GET /title`, `/source`) directly to `chromedriver` + headless Chrome (`--headless=new`)—zero Selenium/Playwright wrapper dependencies. |
| **Whitelisted Read-Only Search (`readonly_dir_search`)** | [`src/harness/tools/readonly_search.nim`](src/harness/tools/readonly_search.nim) | Canonicalizes paths (`expandFilename`) to block `..` traversal, symlink escapes, and prefix-collision sibling directories (`/repo` vs `/repo_secret`). Supports `list_roots`, `grep`, and bounded line-numbered `read_file`. |
| **Structural & Agentic Tree-Search (`tree_search` + `--tree-search`)** | [`src/harness/tools/tree_search.nim`](src/harness/tools/tree_search.nim), [`src/harness/agent.nim`](src/harness/agent.nim) | **Tool level**: Bounded-depth directory & multi-language symbol (`proc`/`def`/`class`) tree explorer with Best-First keyword scoring. **Planner level**: `runTreeSearchAgent` expands multi-branch trajectories, replays Python REPL branch history, and scores states via `gemma4:e4b`. |

### Note on Static vs. Self-Contained Relocatable Packaging via `.nims`

While the `nim_harnes` binary itself compiles natively from Nim, CPython (`dlopen()`ing C-extension stdlib modules like `_hashlib` and `_ssl`) and Chromium (spawning multi-process zygote/V8/renderer helpers linked against `libnss3` and `libgbm1`) cannot be linked into single musl `-static` ELF files without losing C extensions or V8 JIT isolation. Instead, [`scripts/provision_runtimes.nims`](scripts/provision_runtimes.nims) implements the production portable-toolchain pattern:
1. Downloads stripped relocatable binary archives (`python-build-standalone` + `Chrome for Testing`) with **zero `apt` Python or `apt` Chromium installed in the container**.
2. Emits `-d:bundledPythonBin=...`, `-d:bundledChromeBin=...`, and `-d:bundledChromeDriverBin=...` into `src/nim.cfg`.
3. Compiles those exact paths into `nim_harnes` via `{.strdefine.}` in [`src/harness/config.nim`](src/harness/config.nim).

---

## 2. Quickstart (Isolated Docker — Recommended)

```bash
# 1. Build isolated image (provisions standalone Python 3.12 + Chrome 158,
#    compiles nim_harnes, runs unit tests, and runs non-root tool selftest):
docker build -t nim-harnes:mvp .

# 2. Run tool & Ollama preflight verification:
docker run --rm nim-harnes:mvp preflight
docker run --rm --shm-size=512m nim-harnes:mvp selftest

# 3. Execute the full 6-task live gemma4:e4b benchmark suite:
docker run --rm --shm-size=512m --security-opt=no-new-privileges:true \
  -v "${PWD}/uat:/app/uat" \
  nim-harnes:mvp benchmark --output-dir:/app/uat

# 4. Run an ad-hoc interactive prompt (ReAct or Best-First Tree-Search):
docker run --rm --shm-size=512m nim-harnes:mvp ask \
  "Use python_repl to compute the SHA-256 hex digest of 'nim-ollama-gemma4'"

docker run --rm --shm-size=512m nim-harnes:mvp ask --tree-search \
  "Find the smallest positive integer x > 1000 where x % 7 == 3 and x % 13 == 5"
```

### Native Host Build & Unit Tests

```bash
# Provision standalone Python + Chrome + ChromeDriver into .runtimes/ via NimScript:
nim --maxLoopIterationsVM:100000000 e scripts/provision_runtimes.nims

# Run deterministic unit & security sandbox tests:
nim c --threads:on -d:ssl --path:src -r tests/test_harness.nim

# Compile optimized release binary:
nim c -d:release --threads:on -d:ssl -o:bin/nim_harnes src/nim_harnes.nim
```

---

## 3. Live `gemma4:e4b` Docker Benchmark Results (`6 / 6 Passed — 100%`)

Executed inside an unprivileged non-root (`UID 10001`, `no-new-privileges:true`) `debian:bookworm-slim` container against **`http://192.168.0.116:11434`** (`Ollama v0.40.19`, **`gemma4:e4b`**, `8.0B` `Q4_K_M`, digest `c6eb396dbd5992bb...`).

- **Full Markdown Report**: [`uat/reports/gemma4_e4b_benchmark_report.md`](uat/reports/gemma4_e4b_benchmark_report.md)
- **Raw JSON Telemetry**: [`uat/logs/benchmark_results.json`](uat/logs/benchmark_results.json)
- **Aggregate Metrics**: `95.81 s` total wall time | `43,264` prompt tokens | `4,915` completion tokens | **`54.06 tok/s`** average decode throughput | `18` live tool invocations

| Task ID | Tool / Capability Tested | Strategy | Verdict | Turns / Nodes | Tool Calls | Wall (ms) | Decode (tok/s) | Verified Ground Truth |
| :--- | :--- | :--- | :---: | :---: | :---: | ---: | ---: | :--- |
| `B01_python_repl_stateful` | Stateful Python REPL (250th prime + $\sum p_i^2$ + SHA-256) | `react_loop` | **PASS** | 4 / 4 | 3 | 20,224.3 | 53.4 | `p250=1583`, `sum=348123`, `ffd2fb0eb208` |
| `B02_chrome_js_dom_inspection` | Headless Chrome + ChromeDriver V8 DOM Execution | `react_loop` | **PASS** | 2 / 2 | 1 | 2,166.1 | 55.2 | `CANARY-29A69`, `DRIFT_INDEX=2337` |
| `B03_readonly_search_and_sandbox` | Whitelisted `grep` + Forbidden Vault Escape Block | `react_loop` | **PASS** | 2 / 2 | 3 | 6,135.5 | 54.3 | `nimbus-v4-salt-8841`, `475`, `ACCESS_DENIED` |
| `B04_structural_tree_search` | 4-Level Nested Codebase `tree_search` + Evaluation | `react_loop` | **PASS** | 6 / 6 | 5 | 8,551.2 | 54.4 | `quorum_math.py` -> `61` |
| `B05_multitool_live_synthesis` | Multi-Tool Synthesis (`readonly_dir_search` + `chrome_browser` + `python_repl`) | `react_loop` | **PASS** | 5 / 5 | 4 | 13,116.1 | 54.1 | `0bac5145910f5901` |
| `B06_agentic_tree_search_planner` | Best-First Multi-Branch Tree-Search (`branchFactor=2`) | `best_first_tree_search` | **PASS** | 2 / 3 | 2 | 45,617.4 | 54.2 | `n=5636`, `digit_sum(n^3)=62` |

---

## 4. Repository Layout

```text
nim-harnes/
|-- Dockerfile                     # Non-root isolated container (zero apt python/chromium)
|-- docker-compose.yml             # One-command isolated Docker benchmark service
|-- nim_harnes.nimble              # Package manifest & tasks (provision, test, bench)
|-- scripts/
|   `-- provision_runtimes.nims    # NimScript standalone Python + Chrome + Driver bundler
|-- src/
|   |-- nim_harnes.nim             # Heavily commented CLI entrypoint
|   `-- harness/
|       |-- config.nim             # Hard-coded host/model locks & runtime resolution
|       |-- types.nim              # Typed chat, tool, telemetry, and tree-search structs
|       |-- ollama_client.nim      # Ollama /api/chat client & nanosecond telemetry parser
|       |-- agent.nim              # ReAct tool loop & Best-First Tree-Search planner
|       |-- benchmark.nim          # 6-task live gemma4:e4b benchmark suite & HTTP fixtures
|       `-- tools/
|           |-- python_repl.nim    # Persistent Base64-framed Python 3 REPL daemon
|           |-- chrome_browser.nim # Native Nim W3C WebDriver HTTP client
|           |-- readonly_search.nim# Canonical-path sandboxed grep & line reader
|           |-- tree_search.nim    # Structural directory & symbol tree ranker
|           `-- registry.nim       # Tool schema publisher & dispatcher
|-- tests/
|   `-- test_harness.nim           # Unit, invariant, & sandbox escape test suite
|-- docs/dev/                      # Architecture, invariants, and testing documentation
`-- uat/                           # Version-trackable benchmark reports & JSON logs
```
