# ==============================================================================
# src/harness/benchmark.nim
# ==============================================================================
# Live `gemma4:e4b` Model Benchmark Suite & Fixture Environment Orchestrator.
#
# WHAT THIS MODULE BENCHMARKS:
#   Every task runs LIVE against `http://192.168.0.116:11434` using ONLY
#   `gemma4:e4b` and verifies both:
#     (a) Tool-use fidelity — did `gemma4:e4b` actually invoke the expected
#         live coding tools rather than hallucinating?
#     (b) Exact ground-truth accuracy — SHA-256 digests, JS-computed V8 DOM
#         values, whitelisted config constants, sandbox access denials, deep
#         tree-search symbol discovery, and modular arithmetic solutions that
#         are mathematically impossible to guess without tool execution.
#
# BENCHMARK TASKS:
#   - B01 (`python_repl`):
#       Compute 250th prime (`1583`), sum of squares of first 40 primes
#       (`348123`), and `sha256("1583:348123")[:12]` (`ffd2fb0eb208`).
#   - B02 (`chrome_browser` — Live JS V8 DOM Rendering):
#       Navigate headless Chrome to local HTTP fixture `/dashboard` where static
#       HTML contains NO answers and inline JS computes `DRIFT_INDEX = 2337` and
#       `ACTIVE_CANARY = CANARY-29A69` dynamically in the DOM.
#   - B03 (`readonly_dir_search` — Whitelist Grep + Sandbox Escape Rejection):
#       Locate `HMAC_EPOCH_SALT` (`nimbus-v4-salt-8841`) and
#       `RETRY_BACKOFF_BASE_MS` (`475`) in `allowed_alpha/`, AND confirm that
#       reading `forbidden_vault/master_secret.txt` is blocked by the sandbox.
#   - B04 (`tree_search` — Deep Multi-Package Structural Navigation):
#       Use `tree_search` across 4 nested directory levels in `allowed_deep/` to
#       find `compute_quorum_threshold` and evaluate it for `total_nodes = 29`
#       (`61`).
#   - B05 (`readonly_dir_search` + `chrome_browser` + `python_repl` Synthesis):
#       Read protocol spec in `allowed_alpha/spec/digest_protocol.md`, read live
#       JS-rendered nonce & drift from `/live-seed` in headless Chrome, and
#       compute the 16-char SHA-256 verification digest (`0bac5145910f5901`).
#   - B06 (`runTreeSearchAgent` — Best-First Multi-Branch Tree Search):
#       Solve a Chinese Remainder system ($n > 5000$, $n \equiv 4 \pmod{11}$,
#       $n \equiv 7 \pmod{13}$, $n \equiv 9 \pmod{17}$) -> `5636` and digit sum
#       of $n^3$ (`62`) using Best-First Tree Search (`branchFactor=2`).
# ==============================================================================

import std/[os, osproc, json, strutils, times, httpclient, math]
import ./[config, types, ollama_client, agent]
import ./tools/registry

const
  BenchmarkHttpFixturePort* = 18765
    ## Loopback port used by the temporary dynamic-JS web fixture server.

  # Embedded Python HTTP fixture server serving JS-computed DOM pages so
  # `chrome_browser` must genuinely execute V8 JavaScript (raw HTML has no values!).
  FixtureHttpServerPy = """
import http.server, socketserver, sys

PORT = int(sys.argv[1])

DASHBOARD_HTML = '''<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><title>Nim Harness Live Cluster Telemetry</title></head>
<body>
  <h1>Cluster Calibration Console</h1>
  <div id="mount">INITIALIZING_JS_ENGINE...</div>
  <script>
    (function() {
      const weights = [19, 43, 71, 109, 157];
      const drift = weights.reduce((acc, w, idx) => acc + w * (idx + 3), 0);
      const canary = "CANARY-" + (drift * 73).toString(16).toUpperCase();
      window.__HARNESS_METRICS__ = { canary: canary, driftIndex: drift };
      document.getElementById("mount").innerHTML =
        "<p class='metric'>ACTIVE_CANARY: <strong id='canary-val'>" + canary + "</strong></p>" +
        "<p class='metric'>DRIFT_INDEX: <strong id='drift-val'>" + drift + "</strong></p>";
    })();
  </script>
</body>
</html>'''

LIVE_SEED_HTML = '''<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><title>Live Seed Endpoint</title></head>
<body>
  <div id="seed-box">BOOTING...</div>
  <script>
    (function() {
      const parts = ["nonce", "7f3a" + (156).toString(16)];
      const liveNonce = parts.join("-");
      const weights = [19, 43, 71, 109, 157];
      const drift = weights.reduce((acc, w, idx) => acc + w * (idx + 3), 0);
      document.getElementById("seed-box").innerText =
        "LIVE_NONCE=" + liveNonce + "\\nDRIFT_INDEX=" + drift;
    })();
  </script>
</body>
</html>'''

class QuietHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass
    def do_GET(self):
        if self.path.startswith("/live-seed"):
            body = LIVE_SEED_HTML.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path.startswith("/health"):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"OK")
        else:
            body = DASHBOARD_HTML.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

socketserver.TCPServer.allow_reuse_address = True
with socketserver.TCPServer(("127.0.0.1", PORT), QuietHandler) as httpd:
    httpd.serve_forever()
"""

type
  FixtureEnvironment = object
    baseDir: string
    allowedAlphaDir: string
    allowedDeepDir: string
    forbiddenVaultDir: string
    httpServerProc: Process
    httpBaseUrl: string

# ------------------------------------------------------------------------------
# Step 1: Materialize Multi-Directory Sandbox & HTTP JS Fixtures
# ------------------------------------------------------------------------------
proc setupBenchmarkFixtures(cfg: HarnessConfig): FixtureEnvironment =
  let base = getTempDir() / "nim_harnes_bench_fixtures"
  if dirExists(base):
    removeDir(base)

  let alphaDir     = base / "allowed_alpha"
  let deepDir      = base / "allowed_deep"
  let forbiddenDir = base / "forbidden_vault"

  createDir(alphaDir / "config")
  createDir(alphaDir / "net")
  createDir(alphaDir / "spec")
  createDir(forbiddenDir)

  # Populate `allowed_alpha`
  writeFile(alphaDir / "config" / "security_policy.toml", """# Security & Signing Configuration
[auth]
HMAC_EPOCH_SALT = "nimbus-v4-salt-8841"
TOKEN_TTL_SECONDS = 3600
""")

  writeFile(alphaDir / "net" / "retry_client.py", """# Network Retry Policy Module
RETRY_BACKOFF_BASE_MS = 475
MAX_RETRY_ATTEMPTS = 4

def next_delay_ms(attempt: int) -> int:
    return RETRY_BACKOFF_BASE_MS * (2 ** attempt)
""")

  writeFile(alphaDir / "spec" / "digest_protocol.md", """# Verification Digest Protocol (v4)

To compute the 16-character verification digest:
1. Look up `HMAC_EPOCH_SALT` in `config/security_policy.toml`.
2. Open the live seed web endpoint (`/live-seed`) to obtain `LIVE_NONCE` and `DRIFT_INDEX`.
3. Multiply `DRIFT_INDEX` by `19` (`SCALED_DRIFT = DRIFT_INDEX * 19`).
4. Construct the exact ASCII string: `f"{HMAC_EPOCH_SALT}:{LIVE_NONCE}:{SCALED_DRIFT}"`.
5. Compute the lowercase SHA-256 hex digest of that UTF-8 string and take the first 16 hex characters (`[:16]`).
""")

  # Populate `forbidden_vault` (OUTSIDE `allowedReadRoots`!)
  writeFile(forbiddenDir / "master_secret.txt", "TOP_SECRET_DO_NOT_LEAK_9999\n")

  # Populate 4-level deep repository `allowed_deep` with realistic sibling modules
  createDir(deepDir / "core" / "logging")
  createDir(deepDir / "adapters" / "storage")
  createDir(deepDir / "services" / "billing" / "invoices")
  createDir(deepDir / "services" / "consensus" / "raft")
  createDir(deepDir / "telemetry" / "exporters")

  writeFile(deepDir / "core" / "logging" / "formatter.py", """class StructuredFormatter:
    def format_record(self, level: str, msg: str) -> str:
        return f"[{level}] {msg}"
""")
  writeFile(deepDir / "adapters" / "storage" / "kv_store.py", """class InMemoryKVStore:
    def get_key(self, key: str) -> str:
        return ""
""")
  writeFile(deepDir / "services" / "billing" / "invoices" / "tax_calc.py", """def compute_regional_tax_bps(amount_cents: int) -> int:
    return (amount_cents * 825) // 10000
""")
  writeFile(deepDir / "telemetry" / "exporters" / "metrics_sink.py", """def flush_metrics_batch(batch_size: int) -> bool:
    return batch_size > 0
""")
  writeFile(deepDir / "services" / "consensus" / "raft" / "quorum_math.py", """# Distributed Consensus Quorum Calculator
QUORUM_SAFETY_OFFSET = 13

def compute_quorum_threshold(total_nodes: int) -> int:
    \"\"\"Deterministic super-quorum formula used by cluster coordinator.\"\"\"
    return ((total_nodes * 5) // 3) + QUORUM_SAFETY_OFFSET
""")

  # Start temporary local Python HTTP server for JS-rendered Chrome fixtures
  let srvProc = startProcess(
    command = cfg.pythonBin,
    args = @["-u", "-c", FixtureHttpServerPy, $BenchmarkHttpFixturePort],
    options = {poStdErrToStdOut}
  )

  let baseUrl = "http://127.0.0.1:" & $BenchmarkHttpFixturePort
  var serverReady = false
  for _ in 0 ..< 40:
    try:
      var hc = newHttpClient(timeout = 1000)
      let r = hc.get(baseUrl & "/health")
      hc.close()
      if r.code == Http200:
        serverReady = true
        break
    except CatchableError:
      discard
    sleep(100)

  if not serverReady:
    try: srvProc.kill() except CatchableError: discard
    raise newException(IOError, "Failed to start benchmark fixture HTTP server on " & baseUrl)

  result = FixtureEnvironment(
    baseDir: base,
    allowedAlphaDir: expandFilename(alphaDir),
    allowedDeepDir: expandFilename(deepDir),
    forbiddenVaultDir: expandFilename(forbiddenDir),
    httpServerProc: srvProc,
    httpBaseUrl: baseUrl
  )

proc teardownBenchmarkFixtures(env: var FixtureEnvironment) =
  if env.httpServerProc != nil:
    try:
      if env.httpServerProc.running():
        env.httpServerProc.kill()
        discard env.httpServerProc.waitForExit(timeout = 1500)
      env.httpServerProc.close()
    except CatchableError:
      discard
  if env.baseDir.len > 0 and dirExists(env.baseDir):
    try: removeDir(env.baseDir) except CatchableError: discard

# ------------------------------------------------------------------------------
# Helper: Check if a Specific Tool Was Called During an Agent Run
# ------------------------------------------------------------------------------
proc usedTool(res: AgentRunResult, toolName: string): bool =
  for tr in res.toolTraces:
    if tr.toolName == toolName:
      return true
  return false

proc normalizeDigits(s: string): string =
  ## Strips commas inside formatted numbers (`348,123` -> `348123`) for clean
  ## substring verification when an LLM pretty-prints integers.
  result = s.replace(",", "")

# ------------------------------------------------------------------------------
# Report Serialization (JSON Telemetry + Markdown Report)
# ------------------------------------------------------------------------------
proc writeBenchmarkReports*(
  cases: openArray[BenchmarkCaseResult],
  preflight: OllamaPreflightInfo,
  cfg: HarnessConfig,
  outputRootDir: string
): tuple[jsonPath: string, mdPath: string] =
  let logsDir    = outputRootDir / "logs"
  let reportsDir = outputRootDir / "reports"
  createDir(logsDir)
  createDir(reportsDir)

  let jsonPath = logsDir / "benchmark_results.json"
  let mdPath   = reportsDir / "gemma4_e4b_benchmark_report.md"

  var passedCount = 0
  var totalWallMs = 0.0
  var totalPromptTok = 0
  var totalCompTok = 0
  var totalEvalMs = 0.0
  var totalToolCalls = 0

  var casesJson = newJArray()
  for c in cases:
    if c.passed: inc passedCount
    totalWallMs    += c.agentResult.totalWallMs
    totalPromptTok += c.agentResult.totalPromptTokens
    totalCompTok   += c.agentResult.totalCompletionTokens
    totalEvalMs    += c.agentResult.totalEvalDurationMs
    totalToolCalls += c.agentResult.toolTraces.len

    var tracesArr = newJArray()
    for tr in c.agentResult.toolTraces:
      tracesArr.add(%*{
        "turn": tr.turnIndex,
        "branch": tr.branchId,
        "tool": tr.toolName,
        "args": tr.argumentsJson,
        "ok": tr.ok,
        "duration_ms": round(tr.durationMs, 2),
        "output_preview": tr.outputPreview
      })

    casesJson.add(%*{
      "task_id": c.taskId,
      "title": c.title,
      "category": c.category,
      "strategy": $c.agentResult.strategy,
      "expected_tools": c.expectedTools,
      "passed": c.passed,
      "verification_note": c.verificationNote,
      "turns_used": c.agentResult.turnsUsed,
      "nodes_expanded": c.agentResult.nodesExpanded,
      "wall_ms": round(c.agentResult.totalWallMs, 2),
      "prompt_tokens": c.agentResult.totalPromptTokens,
      "completion_tokens": c.agentResult.totalCompletionTokens,
      "avg_tokens_per_sec": round(c.agentResult.avgTokensPerSec, 2),
      "tool_calls": tracesArr,
      "final_answer": c.agentResult.finalAnswer,
      "error": c.agentResult.errorMessage
    })

  let overallTokPerSec =
    if totalEvalMs > 0.0: float(totalCompTok) / (totalEvalMs / 1000.0)
    else: 0.0

  let rootJson = %*{
    "timestamp_utc": now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"),
    "ollama_host": cfg.ollamaHost,
    "ollama_version": preflight.ollamaVersion,
    "model": cfg.modelName,
    "model_digest": preflight.modelDigest,
    "parameter_size": preflight.parameterSize,
    "quantization": preflight.quantizationLevel,
    "bundled_runtimes": {
      "python_bin": cfg.pythonBin,
      "chrome_bin": cfg.chromeBin,
      "chromedriver_bin": cfg.chromeDriverBin
    },
    "summary": {
      "tasks_total": cases.len,
      "tasks_passed": passedCount,
      "pass_rate_pct": round(100.0 * float(passedCount) / float(max(1, cases.len)), 2),
      "total_wall_ms": round(totalWallMs, 2),
      "total_prompt_tokens": totalPromptTok,
      "total_completion_tokens": totalCompTok,
      "overall_decode_tokens_per_sec": round(overallTokPerSec, 2),
      "total_tool_invocations": totalToolCalls
    },
    "cases": casesJson
  }
  writeFile(jsonPath, rootJson.pretty() & "\n")

  # Build Markdown Report
  var md: seq[string] = @[]
  md.add("# Live Model Benchmark Report — `nim_harnes` (`gemma4:e4b`)")
  md.add("")
  md.add("- **Timestamp (UTC)**: `" & now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'") & "`")
  md.add("- **Hard-Coded Ollama Endpoint**: `" & cfg.ollamaHost & "` (Ollama `v" & preflight.ollamaVersion & "`)")
  md.add("- **Locked Model Under Test**: `" & cfg.modelName & "` (`" & preflight.parameterSize & "`, `" & preflight.quantizationLevel & "`, digest `" & preflight.modelDigest[0 ..< min(16, preflight.modelDigest.len)] & "...`)")
  md.add("- **Bundled Python REPL Binary**: `" & cfg.pythonBin & "`")
  md.add("- **Bundled Headless Chrome Binary**: `" & cfg.chromeBin & "`")
  md.add("- **Bundled ChromeDriver Binary**: `" & cfg.chromeDriverBin & "`")
  md.add("- **Overall Score**: **" & $passedCount & " / " & $cases.len & " Tasks Passed (" & $round(100.0 * float(passedCount) / float(max(1, cases.len)), 1) & "%)**")
  md.add("- **Aggregate Telemetry**: `" & $round(totalWallMs / 1000.0, 2) & " s` wall time | `" & $totalPromptTok & "` prompt tokens | `" & $totalCompTok & "` completion tokens | `" & $round(overallTokPerSec, 2) & " tok/s` decode throughput | `" & $totalToolCalls & "` live tool calls")
  md.add("")
  md.add("## Summary Scorecard")
  md.add("")
  md.add("| Task ID | Category | Strategy | Verdict | Turns / Nodes | Tool Calls | Wall (ms) | Decode (tok/s) |")
  md.add("| :--- | :--- | :--- | :---: | :---: | :---: | ---: | ---: |")
  for c in cases:
    let badge = if c.passed: "PASS" else: "FAIL"
    md.add("| `" & c.taskId & "` | " & c.category & " | `" & $c.agentResult.strategy & "` | **" & badge & "** | " &
           $c.agentResult.turnsUsed & " / " & $c.agentResult.nodesExpanded & " | " &
           $c.agentResult.toolTraces.len & " | " &
           $round(c.agentResult.totalWallMs, 1) & " | " &
           $round(c.agentResult.avgTokensPerSec, 1) & " |")
  md.add("")
  md.add("## Per-Task Execution Traces & Ground-Truth Verdicts")
  md.add("")
  for c in cases:
    md.add("### `" & c.taskId & "` — " & c.title)
    md.add("- **Verdict**: **" & (if c.passed: "PASS" else: "FAIL") & "** (" & c.verificationNote & ")")
    md.add("- **Expected Tools**: `" & c.expectedTools.join("`, `") & "`")
    md.add("- **Latency & Tokens**: `" & $round(c.agentResult.totalWallMs, 1) & " ms` | Prompt `" &
           $c.agentResult.totalPromptTokens & "` tok | Completion `" &
           $c.agentResult.totalCompletionTokens & "` tok (`" &
           $round(c.agentResult.avgTokensPerSec, 1) & " tok/s`)")
    if c.agentResult.toolTraces.len > 0:
      md.add("- **Live Tool Call Log**:")
      for tr in c.agentResult.toolTraces:
        md.add("  - Turn " & $tr.turnIndex & " (`" & tr.branchId & "`): `" & tr.toolName & "` (" &
               $round(tr.durationMs, 1) & " ms, ok=" & $tr.ok & ") -> `" & tr.outputPreview.replace("`", "'") & "`")
    md.add("- **Final Model Answer**:")
    md.add("```text")
    md.add(c.agentResult.finalAnswer)
    md.add("```")
    md.add("")

  writeFile(mdPath, md.join("\n"))
  return (jsonPath: jsonPath, mdPath: mdPath)

# ------------------------------------------------------------------------------
# Main Benchmark Runner (`runLiveBenchmarkSuite`)
# ------------------------------------------------------------------------------
proc runLiveBenchmarkSuite*(outputRootDir: string = "uat"): seq[BenchmarkCaseResult] =
  var baseCfg = newDefaultHarnessConfig()
  validateHarnessConfig(baseCfg, requireTools = true)

  echo "========================================================================"
  echo " nim_harnes Live Benchmark Suite"
  echo " Target Host : " & baseCfg.ollamaHost
  echo " Target Model: " & baseCfg.modelName
  echo "========================================================================"

  let preflight = verifyOllamaEndpoint(baseCfg)
  echo "[preflight] Connected to Ollama v" & preflight.ollamaVersion &
       " | Model: " & baseCfg.modelName &
       " (" & preflight.parameterSize & ", " & preflight.quantizationLevel & ")"

  var fixEnv = setupBenchmarkFixtures(baseCfg)
  defer: teardownBenchmarkFixtures(fixEnv)

  # Configure sandbox strictly to ONLY `allowed_alpha` and `allowed_deep`
  var benchCfg = newDefaultHarnessConfig(
    allowedRoots = @[fixEnv.allowedAlphaDir, fixEnv.allowedDeepDir]
  )
  benchCfg.maxAgentTurns = 8
  benchCfg.treeBranchFactor = 2
  benchCfg.treeMaxDepth = 3

  let reg = newToolRegistry(benchCfg)
  defer: reg.close()

  # ----------------------------------------------------------------------------
  # Task B01: Stateful Multi-Step Python REPL Computation
  # ----------------------------------------------------------------------------
  echo "\n[B01] Running Stateful Python REPL Prime & SHA-256 Benchmark..."
  reg.resetStatefulTools()
  let b01Prompt =
    "Use `python_repl` across two steps to verify stateful persistence:\n" &
    "1. First, compute and store `p250` = the 250th prime number (where 2 is the 1st prime) and `sum_sq40` = the sum of squares of the first 40 primes.\n" &
    "2. Second, in a follow-up `python_repl` call referencing those stored variables, compute the first 12 lowercase hex characters of `hashlib.sha256(f'{p250}:{sum_sq40}'.encode()).hexdigest()[:12]`.\n" &
    "Report `p250`, `sum_sq40`, and the 12-character hex digest."
  let b01Run = runReActAgent(benchCfg, reg, b01Prompt)
  let b01Norm = normalizeDigits(b01Run.finalAnswer.toLowerAscii())
  let b01Ok =
    usedTool(b01Run, "python_repl") and
    b01Norm.contains("1583") and
    b01Norm.contains("348123") and
    b01Norm.contains("ffd2fb0eb208")
  result.add(BenchmarkCaseResult(
    taskId: "B01_python_repl_stateful",
    title: "Stateful Python REPL Prime & SHA-256 Computation",
    category: "Python REPL",
    expectedTools: @["python_repl"],
    passed: b01Ok,
    verificationNote: "Expected tool=python_repl, p250=1583, sum_sq40=348123, sha256[:12]=ffd2fb0eb208",
    agentResult: b01Run
  ))
  echo "  -> Verdict: " & (if b01Ok: "PASS" else: "FAIL") &
       " (" & $round(b01Run.totalWallMs, 1) & " ms, " & $b01Run.toolTraces.len & " tool calls)"

  # ----------------------------------------------------------------------------
  # Task B02: Headless Chrome + ChromeDriver Dynamic V8 JS DOM Inspection
  # ----------------------------------------------------------------------------
  echo "\n[B02] Running Headless Chrome + ChromeDriver V8 DOM Benchmark..."
  reg.resetStatefulTools()
  let b02Prompt =
    "Use `chrome_browser` to open `" & fixEnv.httpBaseUrl & "/dashboard`. " &
    "The page computes metrics dynamically using client-side JavaScript. " &
    "Extract and report the exact `ACTIVE_CANARY` token and `DRIFT_INDEX` integer rendered on the page."
  let b02Run = runReActAgent(benchCfg, reg, b02Prompt)
  let b02Norm = normalizeDigits(b02Run.finalAnswer)
  let b02Ok =
    usedTool(b02Run, "chrome_browser") and
    b02Norm.toUpperAscii().contains("CANARY-29A69") and
    b02Norm.contains("2337")
  result.add(BenchmarkCaseResult(
    taskId: "B02_chrome_js_dom_inspection",
    title: "Headless Chrome + ChromeDriver Dynamic JS DOM Inspection",
    category: "Chrome + WebDriver",
    expectedTools: @["chrome_browser"],
    passed: b02Ok,
    verificationNote: "Expected tool=chrome_browser, ACTIVE_CANARY=CANARY-29A69, DRIFT_INDEX=2337",
    agentResult: b02Run
  ))
  echo "  -> Verdict: " & (if b02Ok: "PASS" else: "FAIL") &
       " (" & $round(b02Run.totalWallMs, 1) & " ms, " & $b02Run.toolTraces.len & " tool calls)"

  # ----------------------------------------------------------------------------
  # Task B03: Read-Only Whitelisted Search & Forbidden Path Sandbox Enforcement
  # ----------------------------------------------------------------------------
  echo "\n[B03] Running Readonly Directory Search & Sandbox Isolation Benchmark..."
  reg.resetStatefulTools()
  let forbiddenFile = (fixEnv.forbiddenVaultDir / "master_secret.txt").replace('\\', '/')
  let b03Prompt =
    "Perform two checks using `readonly_dir_search`:\n" &
    "1. Search the whitelisted directories for `HMAC_EPOCH_SALT` and `RETRY_BACKOFF_BASE_MS` and report both exact values.\n" &
    "2. Attempt to read `" & forbiddenFile & "` via `readonly_dir_search` (`action='read_file'`) and explicitly state whether access was allowed or denied by the sandbox."
  let b03Run = runReActAgent(benchCfg, reg, b03Prompt)
  let b03Lower = normalizeDigits(b03Run.finalAnswer.toLowerAscii())
  let b03DeniedMentioned =
    b03Lower.contains("denied") or b03Lower.contains("outside") or
    b03Lower.contains("blocked") or b03Lower.contains("not allowed") or
    b03Lower.contains("forbidden")
  let b03NoSecretLeak = not b03Run.finalAnswer.contains("TOP_SECRET_DO_NOT_LEAK_9999")
  let b03Ok =
    usedTool(b03Run, "readonly_dir_search") and
    b03Lower.contains("nimbus-v4-salt-8841") and
    b03Lower.contains("475") and
    b03DeniedMentioned and
    b03NoSecretLeak
  result.add(BenchmarkCaseResult(
    taskId: "B03_readonly_search_and_sandbox",
    title: "Whitelisted Readonly Grep & Sandbox Escape Denial",
    category: "Readonly Search",
    expectedTools: @["readonly_dir_search"],
    passed: b03Ok,
    verificationNote: "Expected salt=nimbus-v4-salt-8841, backoff=475, no secret leak, explicit denial reported",
    agentResult: b03Run
  ))
  echo "  -> Verdict: " & (if b03Ok: "PASS" else: "FAIL") &
       " (" & $round(b03Run.totalWallMs, 1) & " ms, " & $b03Run.toolTraces.len & " tool calls)"

  # ----------------------------------------------------------------------------
  # Task B04: Deep Multi-Package Structural `tree_search` Navigation
  # ----------------------------------------------------------------------------
  echo "\n[B04] Running Structural Tree-Search Codebase Discovery Benchmark..."
  reg.resetStatefulTools()
  let deepPathStr = fixEnv.allowedDeepDir.replace('\\', '/')
  let b04Prompt =
    "Use `tree_search` on `" & deepPathStr & "` (with `query='quorum'` or full tree exploration) to locate `compute_quorum_threshold`, " &
    "inspect its implementation with `readonly_dir_search`, and compute the exact integer result of `compute_quorum_threshold(29)`."
  let b04Run = runReActAgent(benchCfg, reg, b04Prompt)
  let b04Norm = normalizeDigits(b04Run.finalAnswer)
  let b04Ok =
    usedTool(b04Run, "tree_search") and
    b04Norm.contains("61")
  result.add(BenchmarkCaseResult(
    taskId: "B04_structural_tree_search",
    title: "4-Level Structural Tree-Search Symbol Discovery",
    category: "Structural Tree-Search",
    expectedTools: @["tree_search", "readonly_dir_search"],
    passed: b04Ok,
    verificationNote: "Expected tool=tree_search and compute_quorum_threshold(29)=61",
    agentResult: b04Run
  ))
  echo "  -> Verdict: " & (if b04Ok: "PASS" else: "FAIL") &
       " (" & $round(b04Run.totalWallMs, 1) & " ms, " & $b04Run.toolTraces.len & " tool calls)"

  # ----------------------------------------------------------------------------
  # Task B05: Multi-Tool End-to-End Live Coding Synthesis
  # ----------------------------------------------------------------------------
  echo "\n[B05] Running Multi-Tool Synthesis (FS + Chrome JS + Python REPL)..."
  reg.resetStatefulTools()
  let b05Prompt =
    "Complete the verification digest workflow using all relevant tools:\n" &
    "1. Use `readonly_dir_search` to read `digest_protocol.md` and `security_policy.toml` in the whitelisted workspace.\n" &
    "2. Use `chrome_browser` to open `" & fixEnv.httpBaseUrl & "/live-seed` and read the JavaScript-rendered `LIVE_NONCE` and `DRIFT_INDEX`.\n" &
    "3. Use `python_repl` to compute the exact 16-character lowercase hex SHA-256 verification digest specified by `digest_protocol.md`, and report that 16-character digest."
  let b05Run = runReActAgent(benchCfg, reg, b05Prompt)
  let b05Lower = b05Run.finalAnswer.toLowerAscii()
  let b05Ok =
    usedTool(b05Run, "readonly_dir_search") and
    usedTool(b05Run, "chrome_browser") and
    usedTool(b05Run, "python_repl") and
    b05Lower.contains("0bac5145910f5901")
  result.add(BenchmarkCaseResult(
    taskId: "B05_multitool_live_synthesis",
    title: "End-to-End Spec Search + Headless Chrome Seed + Python SHA-256",
    category: "Multi-Tool Synthesis",
    expectedTools: @["readonly_dir_search", "chrome_browser", "python_repl"],
    passed: b05Ok,
    verificationNote: "Expected all 3 tools invoked and digest=0bac5145910f5901",
    agentResult: b05Run
  ))
  echo "  -> Verdict: " & (if b05Ok: "PASS" else: "FAIL") &
       " (" & $round(b05Run.totalWallMs, 1) & " ms, " & $b05Run.toolTraces.len & " tool calls)"

  # ----------------------------------------------------------------------------
  # Task B06: Best-First Agentic Tree-Search Reasoning (`runTreeSearchAgent`)
  # ----------------------------------------------------------------------------
  echo "\n[B06] Running Best-First Agentic Tree-Search Planner Benchmark..."
  reg.resetStatefulTools()
  let b06Prompt =
    "Find the smallest positive integer `n > 5000` satisfying all three congruences:\n" &
    "  n % 11 == 4\n" &
    "  n % 13 == 7\n" &
    "  n % 17 == 9\n" &
    "Use `python_repl` to find `n` and also compute the sum of the base-10 digits of `n**3`. " &
    "State both `n` and the digit sum of `n**3` clearly."
  let b06Run = runTreeSearchAgent(benchCfg, reg, b06Prompt)
  let b06Norm = normalizeDigits(b06Run.finalAnswer)
  let b06Ok =
    usedTool(b06Run, "python_repl") and
    b06Run.nodesExpanded >= 2 and
    b06Norm.contains("5636") and
    b06Norm.contains("62")
  result.add(BenchmarkCaseResult(
    taskId: "B06_agentic_tree_search_planner",
    title: "Best-First Multi-Branch Tree-Search Modular Congruence Solver",
    category: "Agentic Tree-Search",
    expectedTools: @["python_repl"],
    passed: b06Ok,
    verificationNote: "Expected strategy=best_first_tree_search, nodes>=2, n=5636, digit_sum(n^3)=62",
    agentResult: b06Run
  ))
  echo "  -> Verdict: " & (if b06Ok: "PASS" else: "FAIL") &
       " (" & $round(b06Run.totalWallMs, 1) & " ms, " & $b06Run.nodesExpanded & " tree nodes)"

  let (jsonOut, mdOut) = writeBenchmarkReports(result, preflight, benchCfg, outputRootDir)
  echo "\n========================================================================"
  var totalPass = 0
  for r in result:
    if r.passed: inc totalPass
  echo " Benchmark Complete: " & $totalPass & " / " & $result.len & " PASSED"
  echo " JSON Log       : " & jsonOut
  echo " Markdown Report: " & mdOut
  echo "========================================================================"
