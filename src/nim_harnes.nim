# ==============================================================================
# src/nim_harnes.nim
# ==============================================================================
# Main Executable Entry Point for `nim_harnes`.
#
# OVERVIEW:
#   `nim_harnes` is a self-contained Nim LLM agent & benchmarking harness locked
#   strictly to:
#     - Ollama Server : `http://192.168.0.116:11434` (`config.OllamaHostUrl`)
#     - Target Model  : `gemma4:e4b`                 (`config.LockedModelName`)
#
#   And equipped with four live, deterministic coding tools:
#     1. `python_repl`         — Stateful Python 3 REPL subprocess backed by
#                                standalone `python-build-standalone`.
#     2. `chrome_browser`      — Native Nim W3C WebDriver client controlling
#                                standalone headless `chrome` + `chromedriver`.
#     3. `readonly_dir_search` — Canonical-path sandboxed read-only grep &
#                                line-numbered file reader over whitelisted dirs.
#     4. `tree_search`         — Bounded-depth directory & code-symbol tree
#                                explorer + Best-First Agentic Tree-Search mode.
#
# CLI SUBCOMMANDS:
#   nim_harnes preflight
#       Verifies connectivity to `http://192.168.0.116:11434`, confirms
#       `gemma4:e4b` availability, and prints resolved standalone tool paths.
#
#   nim_harnes selftest
#       Smoke-tests all four local live coding tools (`python_repl` statefulness,
#       headless `chrome_browser` `data:text/html` JS evaluation, whitelisted
#       `readonly_dir_search` + sandbox block, and `tree_search`) WITHOUT needing
#       an LLM round-trip.
#
#   nim_harnes ask "<prompt>" [--root:<dir>]... [--tree-search] [--think]
#       Runs an interactive prompt against `gemma4:e4b` with all four live tools
#       using either the iterative ReAct loop (default) or Best-First Tree Search
#       (`--tree-search`).
#
#   nim_harnes benchmark [--output-dir:<dir>]
#       Executes the 6-task live `gemma4:e4b` benchmark suite and writes JSON +
#       Markdown telemetry reports under `<output-dir>/` (default: `uat/`).
# ==============================================================================

import std/[os, json, strutils, parseopt, math]
import ./harness/[config, types, ollama_client, agent, benchmark]
import ./harness/tools/registry

proc printHelp() =
  echo """
nim_harnes v0.1.0 — Nim Ollama LLM Harness (Locked to gemma4:e4b @ http://192.168.0.116:11434)

USAGE:
  nim_harnes <subcommand> [options]

SUBCOMMANDS:
  preflight                  Verify Ollama host, gemma4:e4b model, and bundled binaries
  selftest                   Smoke-test Python REPL, Headless Chrome, Readonly Search & Tree-Search
  ask "<prompt>"             Run an agent task with live coding tools on gemma4:e4b
  benchmark                  Execute the 6-task live gemma4:e4b benchmark suite

OPTIONS:
  --root:<path>              Add a whitelisted read-only directory (repeatable)
  --tree-search              Use Best-First Tree-Search planner instead of single-path ReAct
  --think                    Enable Gemma 4 thinking trace (`think: true`)
  --output-dir:<path>        Output root directory for `benchmark` (default: uat)
  -h, --help                 Display this help message
"""

# ------------------------------------------------------------------------------
# Subcommand: `selftest` — Deterministic Smoke Verification of All 4 Tools
# ------------------------------------------------------------------------------
proc runLocalSelfTest(roots: seq[string]): int =
  let cfg = newDefaultHarnessConfig(roots)
  validateHarnessConfig(cfg, requireTools = true)

  echo "[selftest] Host Lock   : " & cfg.ollamaHost
  echo "[selftest] Model Lock  : " & cfg.modelName
  echo "[selftest] Python Bin  : " & cfg.pythonBin
  echo "[selftest] Chrome Bin  : " & cfg.chromeBin
  echo "[selftest] Driver Bin  : " & cfg.chromeDriverBin
  echo "[selftest] Read Roots  : " & $cfg.allowedReadRoots

  let reg = newToolRegistry(cfg)
  defer: reg.close()

  # 1. Verify stateful Python REPL across 2 calls
  let r1 = reg.dispatchToolCall(ToolCallRequest(
    id: "t1", name: "python_repl", arguments: %*{"code": "acc = 21 * 2"}
  ))
  let r2 = reg.dispatchToolCall(ToolCallRequest(
    id: "t2", name: "python_repl", arguments: %*{"code": "acc + 8"}
  ))
  if not (r1.ok and r2.ok and r2.output.contains("50")):
    stderr.writeLine("[selftest][FAIL] python_repl failed state check: " & r2.output)
    return 1
  echo "[selftest][PASS] python_repl stateful execution (" & $round(r1.durationMs + r2.durationMs, 1) & " ms)"

  # 2. Verify Headless Chrome + ChromeDriver V8 JS execution on `data:text/html`
  let rBrowser = reg.dispatchToolCall(ToolCallRequest(
    id: "t3",
    name: "chrome_browser",
    arguments: %*{
      "action": "navigate",
      "url": "data:text/html,<html><title>SelfTest</title><body><div id='x'></div><script>document.getElementById('x').innerText='CHROME_V8_OK_'+(6*9);</script></body></html>"
    }
  ))
  if not (rBrowser.ok and rBrowser.output.contains("CHROME_V8_OK_54")):
    stderr.writeLine("[selftest][FAIL] chrome_browser failed V8 check: " & rBrowser.output)
    return 1
  echo "[selftest][PASS] chrome_browser W3C WebDriver + V8 DOM (" & $round(rBrowser.durationMs, 1) & " ms)"

  # 3. Verify `readonly_dir_search` whitelist + traversal block
  let rRoots = reg.dispatchToolCall(ToolCallRequest(
    id: "t4", name: "readonly_dir_search", arguments: %*{"action": "list_roots"}
  ))
  let rBlocked = reg.dispatchToolCall(ToolCallRequest(
    id: "t5", name: "readonly_dir_search", arguments: %*{"action": "read_file", "path": "../../etc/passwd"}
  ))
  if not (rRoots.ok and (not rBlocked.ok) and rBlocked.output.contains("ACCESS_DENIED")):
    stderr.writeLine("[selftest][FAIL] readonly_dir_search sandbox check failed: " & rBlocked.output)
    return 1
  echo "[selftest][PASS] readonly_dir_search whitelist & traversal denial (" & $round(rBlocked.durationMs, 2) & " ms)"

  # 4. Verify `tree_search`
  let rTree = reg.dispatchToolCall(ToolCallRequest(
    id: "t6", name: "tree_search", arguments: %*{"max_depth": 2}
  ))
  if not (rTree.ok and rTree.output.contains("DIRECTORY_TREE")):
    stderr.writeLine("[selftest][FAIL] tree_search failed: " & rTree.output)
    return 1
  echo "[selftest][PASS] tree_search structural outline (" & $round(rTree.durationMs, 2) & " ms)"

  echo "[selftest] ALL 4 LIVE CODING TOOLS VERIFIED SUCCESSFULLY."
  return 0

# ------------------------------------------------------------------------------
# CLI Argument Parser & Entrypoint Dispatch
# ------------------------------------------------------------------------------
proc main(): int =
  var positional: seq[string] = @[]
  var roots: seq[string] = @[]
  var useTreeSearch = false
  var enableThink = false
  var outputDir = "uat"

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd:
      break
    of cmdShortOption, cmdLongOption:
      case p.key.toLowerAscii()
      of "h", "help":
        printHelp()
        return 0
      of "root":
        if p.val.len > 0:
          roots.add(p.val)
      of "tree-search":
        useTreeSearch = true
      of "think":
        enableThink = true
      of "output-dir":
        if p.val.len > 0:
          outputDir = p.val
      else:
        stderr.writeLine("Unknown option: --" & p.key)
        printHelp()
        return 2
    of cmdArgument:
      positional.add(p.key)

  if positional.len == 0:
    printHelp()
    return 0

  let subcmd = positional[0].toLowerAscii()

  case subcmd
  of "preflight":
    let cfg = newDefaultHarnessConfig(roots)
    validateHarnessConfig(cfg, requireTools = false)
    let info = verifyOllamaEndpoint(cfg)
    echo "Ollama Host      : " & info.host & " (v" & info.ollamaVersion & ")"
    echo "Locked Model     : " & cfg.modelName
    echo "Model Digest     : " & info.modelDigest
    echo "Parameter Size   : " & info.parameterSize & " (" & info.quantizationLevel & ")"
    echo "Capabilities     : " & info.capabilities.join(", ")
    echo "Python Binary    : " & (if cfg.pythonBin.len > 0: cfg.pythonBin else: "<missing>")
    echo "Chrome Binary    : " & (if cfg.chromeBin.len > 0: cfg.chromeBin else: "<missing>")
    echo "ChromeDriver Bin : " & (if cfg.chromeDriverBin.len > 0: cfg.chromeDriverBin else: "<missing>")
    return 0

  of "selftest":
    return runLocalSelfTest(roots)

  of "ask":
    if positional.len < 2:
      stderr.writeLine("Error: `ask` requires a prompt argument, e.g.: nim_harnes ask \"Compute 19! in python\"")
      return 2
    let prompt = positional[1 .. ^1].join(" ")
    var cfg = newDefaultHarnessConfig(roots)
    cfg.enableThinking = enableThink
    validateHarnessConfig(cfg, requireTools = true)

    let reg = newToolRegistry(cfg)
    defer: reg.close()

    let runRes =
      if useTreeSearch: runTreeSearchAgent(cfg, reg, prompt)
      else:             runReActAgent(cfg, reg, prompt)

    if runRes.errorMessage.len > 0:
      stderr.writeLine("[error] " & runRes.errorMessage)
      return 1

    echo "=== Tool Trace (" & $runRes.toolTraces.len & " calls, strategy=" & $runRes.strategy & ") ==="
    for tr in runRes.toolTraces:
      echo "  [turn " & $tr.turnIndex & " / " & tr.branchId & "] " & tr.toolName &
           " (" & $round(tr.durationMs, 1) & " ms) -> " & tr.outputPreview
    echo "\n=== Answer (" & $round(runRes.totalWallMs, 1) & " ms, " &
         $round(runRes.avgTokensPerSec, 1) & " tok/s) ==="
    echo runRes.finalAnswer
    return (if runRes.succeeded: 0 else: 1)

  of "benchmark":
    let results = runLiveBenchmarkSuite(outputDir)
    for c in results:
      if not c.passed:
        return 1
    return 0

  else:
    stderr.writeLine("Unknown subcommand: " & subcmd)
    printHelp()
    return 2

when isMainModule:
  quit(main())
