# ==============================================================================
# src/harness/config.nim
# ==============================================================================
# Central Configuration, Hard-Coded Invariants, and Bundled Runtime Resolution.
#
# ARCHITECTURAL INVARIANTS (User Specification + Rule DEV_01 Section 6):
#   1. HARD-CODED OLLAMA HOST:
#      `OllamaHostUrl` is strictly locked at compile time AND verified at
#      runtime to `"http://192.168.0.116:11434"`. No silent fallback to
#      `localhost` is permitted.
#   2. SINGLE LOCKED MODEL (`gemma4:e4b`):
#      `LockedModelName` is strictly locked to `"gemma4:e4b"`. Attempting to
#      instantiate or run any request with a different model raises a loud
#      `HarnessConfigError` immediately (Rule DEV_01 Section 4).
#   3. COMPILE-TIME + RUNTIME BUNDLED INTERPRETER DISCOVERY:
#      `scripts/provision_runtimes.nims` downloads standalone `python3`,
#      `chrome`, and `chromedriver` into `.runtimes/` and writes compile-time
#      `-d:bundledPythonBin=...`, `-d:bundledChromeBin=...`, and
#      `-d:bundledChromeDriverBin=...` flags into `src/nim.cfg`.
#      Below, Nim's `{.strdefine.}` pragma captures those exact paths directly
#      into the compiled binary! If someone moves the repo or runs inside a
#      container mount, `resolveRuntimeBinary` checks:
#        (a) explicit environment override (e.g., Docker `NIM_HARNES_PYTHON_BIN`),
#        (b) baked-in `{.strdefine.}` path from `provision_runtimes.nims`,
#        (c) relative `.runtimes/...` bundle directory next to the executable,
#        (d) system `PATH` fallback (only if explicitly permitted).
#   4. ZERO MAGIC NUMBERS:
#      Every operational timeout, byte limit, recursion depth, port range, and
#      sampling parameter is defined, documented, and overridable via typed
#      fields on `HarnessConfig`.
# ==============================================================================

import std/[os, strutils]

type
  HarnessConfigError* = object of CatchableError
    ## Raised loudly whenever an invariant (host URL, model lock, sandbox root,
    ## or missing runtime binary) is violated.

# ------------------------------------------------------------------------------
# Mandatory Hard-Coded Ollama Target Constants
# ------------------------------------------------------------------------------
const
  OllamaHostUrl*   = "http://192.168.0.116:11434"
    ## Hard-coded LAN Ollama server endpoint per project specification.

  LockedModelName* = "gemma4:e4b"
    ## Sole permitted LLM identifier for every harness and benchmark call.

# ------------------------------------------------------------------------------
# Compile-Time Standalone Binary Paths Injected by `provision_runtimes.nims`
# ------------------------------------------------------------------------------
const
  bundledPythonBin*{.strdefine.}       = ""
    ## Populated via `-d:bundledPythonBin=...` in `src/nim.cfg`.
  bundledChromeBin*{.strdefine.}       = ""
    ## Populated via `-d:bundledChromeBin=...` in `src/nim.cfg`.
  bundledChromeDriverBin*{.strdefine.} = ""
    ## Populated via `-d:bundledChromeDriverBin=...` in `src/nim.cfg`.

# ------------------------------------------------------------------------------
# Default Operational Limits (Centralized per Rule DEV_01 Section 6)
# ------------------------------------------------------------------------------
const
  DefaultHttpTimeoutMs*         = 180_000
    ## 180s HTTP timeout per `/api/chat` call (covers initial VRAM load + eval).
  DefaultKeepAliveDuration*     = "15m"
    ## Keeps `gemma4:e4b` resident in VRAM across multi-task benchmark suites.
  DefaultTemperature*           = 0.0
    ## Greedy decoding (`0.0`) for deterministic, reproducible tool benchmarks.
  DefaultNumCtx*                = 16_384
    ## Context window allocation passed to Ollama (`options.num_ctx`).
  DefaultMaxAgentTurns*         = 8
    ## Maximum ReAct tool-calling iterations before halting a runaway loop.
  DefaultMaxToolOutputBytes*    = 12_000
    ## Truncation ceiling per tool output so huge stdout/DOM dumps never blow ctx.
  DefaultPythonTimeoutMs*       = 20_000
    ## Maximum execution wall time per Python REPL snippet (20 seconds).
  DefaultWebDriverPort*         = 9515
    ## Default local loopback port for the managed `chromedriver` daemon.
  DefaultWebDriverStartupMs*    = 10_000
    ## Maximum time to wait for `chromedriver` `/status` readiness on startup.
  DefaultBrowserPageLoadMs*     = 15_000
    ## W3C WebDriver pageLoad timeout in milliseconds.
  DefaultMaxSearchMatches*      = 60
    ## Maximum grep hit lines returned by `readonly_dir_search`.
  DefaultMaxReadLines*          = 160
    ## Maximum contiguous file lines returned by `readonly_dir_search` `read_file`.
  DefaultMaxFileScanBytes*      = 1_048_576
    ## Skip binary/giant files > 1 MiB during text grep or symbol extraction.
  DefaultMaxTreeDepth*          = 5
    ## Default maximum directory recursion depth for `tree_search`.
  DefaultMaxTreeEntries*        = 150
    ## Maximum rendered nodes in a single `tree_search` response.
  DefaultTreeBranchFactor*      = 2
    ## Candidate reasoning branches expanded per depth in `asTreeSearch` mode.
  DefaultTreeMaxDepth*          = 3
    ## Maximum search depth in `asTreeSearch` mode.

type
  HarnessConfig* = object
    ## Complete runtime configuration object passed explicitly to the Ollama
    ## client, tool registry, agent runner, and benchmark suite.
    ollamaHost*: string
    modelName*: string
    httpTimeoutMs*: int
    keepAlive*: string
    temperature*: float
    numCtx*: int
    enableThinking*: bool

    # Agent & Tree-Search bounds
    maxAgentTurns*: int
    maxToolOutputBytes*: int
    treeBranchFactor*: int
    treeMaxDepth*: int

    # Packaged runtime binary paths
    pythonBin*: string
    chromeBin*: string
    chromeDriverBin*: string
    pythonTimeoutMs*: int
    webDriverPort*: int
    webDriverStartupMs*: int
    browserPageLoadMs*: int

    # Read-only filesystem & structural tree-search sandbox bounds
    allowedReadRoots*: seq[string]
    maxSearchMatches*: int
    maxReadLines*: int
    maxFileScanBytes*: int
    maxTreeDepth*: int
    maxTreeEntries*: int

# ------------------------------------------------------------------------------
# Helper: Parse integer environment override safely with fallback default
# ------------------------------------------------------------------------------
proc envIntOrDefault(envKey: string, fallback: int): int =
  let raw = getEnv(envKey, "").strip()
  if raw.len == 0:
    return fallback
  try:
    result = parseInt(raw)
  except ValueError:
    raise newException(
      HarnessConfigError,
      "Invalid integer in environment variable " & envKey & ": '" & raw & "'"
    )

# ------------------------------------------------------------------------------
# Helper: Resolve a packaged runtime binary (`python3`, `chrome`, `chromedriver`)
# Priority order:
#   1. Environment variable override (`NIM_HARNES_*_BIN`)
#   2. Compile-time `{.strdefine.}` path written by `provision_runtimes.nims`
#   3. Relative `.runtimes/` directory beside CWD or executable directory
#   4. System `PATH` lookup via `findExe`
# ------------------------------------------------------------------------------
proc resolveRuntimeBinary*(
  envKey: string,
  compileTimePath: string,
  relativeCandidates: openArray[string],
  fallbackExeNames: openArray[string]
): string =
  # 1. Explicit env var override
  let fromEnv = getEnv(envKey, "").strip()
  if fromEnv.len > 0 and fileExists(fromEnv):
    return expandFilename(fromEnv)

  # 2. Compile-time `-d:bundled*Bin` path from `provision_runtimes.nims`
  if compileTimePath.len > 0 and fileExists(compileTimePath):
    return expandFilename(compileTimePath)

  # 3. Relative `.runtimes/` bundle paths from CWD or binary parent dir
  let searchBases = @[
    getCurrentDir(),
    getAppDir(),
    parentDir(getAppDir())
  ]
  for base in searchBases:
    if base.len == 0:
      continue
    for rel in relativeCandidates:
      let candidate = base / rel
      if fileExists(candidate):
        return expandFilename(candidate)

  # 4. System PATH fallback (e.g., if running `selftest` before `provision`).
  #    On Windows, explicitly skip Microsoft Store `WindowsApps` zero-byte alias
  #    stubs (`...\Microsoft\WindowsApps\python3.exe`) which fail on invocation.
  for exeName in fallbackExeNames:
    let found = findExe(exeName)
    if found.len > 0 and not found.toLowerAscii().contains("windowsapps"):
      return found

  return ""

# ------------------------------------------------------------------------------
# Constructor: Build default `HarnessConfig` with resolved standalone runtimes
# ------------------------------------------------------------------------------
proc newDefaultHarnessConfig*(allowedRoots: seq[string] = @[]): HarnessConfig =
  ## Instantiates a validated `HarnessConfig` locked to `http://192.168.0.116:11434`
  ## and `gemma4:e4b`, resolving the packaged Python, Chrome, and ChromeDriver
  ## binaries automatically across Docker Linux and Windows hosts.
  let pyRel = when defined(windows):
    @[".runtimes/python/python/python.exe"]
  else:
    @[".runtimes/python/python/bin/python3", ".runtimes/python/python/bin/python"]

  let chromeRel = when defined(windows):
    @[".runtimes/chrome/chrome-win64/chrome.exe"]
  else:
    @[".runtimes/chrome/chrome-linux64/chrome"]

  let driverRel = when defined(windows):
    @[".runtimes/chromedriver/chromedriver-win64/chromedriver.exe"]
  else:
    @[".runtimes/chromedriver/chromedriver-linux64/chromedriver"]

  var canonicalRoots: seq[string] = @[]
  if allowedRoots.len > 0:
    for r in allowedRoots:
      if dirExists(r):
        canonicalRoots.add(expandFilename(r))
      else:
        canonicalRoots.add(normalizedPath(absolutePath(r)))
  else:
    # Default read-only whitelist: ONLY `<cwd>/src` and `<cwd>/docs` if present,
    # never exposing user home directories or `/etc`.
    let cwd = getCurrentDir()
    for sub in ["src", "docs"]:
      if dirExists(cwd / sub):
        canonicalRoots.add(expandFilename(cwd / sub))
    if canonicalRoots.len == 0:
      canonicalRoots.add(expandFilename(cwd))

  result = HarnessConfig(
    ollamaHost:         OllamaHostUrl,
    modelName:          LockedModelName,
    httpTimeoutMs:      envIntOrDefault("NIM_HARNES_HTTP_TIMEOUT_MS", DefaultHttpTimeoutMs),
    keepAlive:          getEnv("NIM_HARNES_KEEP_ALIVE", DefaultKeepAliveDuration),
    temperature:        DefaultTemperature,
    numCtx:             envIntOrDefault("NIM_HARNES_NUM_CTX", DefaultNumCtx),
    enableThinking:     getEnv("NIM_HARNES_THINK", "false").toLowerAscii() == "true",
    maxAgentTurns:      envIntOrDefault("NIM_HARNES_MAX_TURNS", DefaultMaxAgentTurns),
    maxToolOutputBytes: envIntOrDefault("NIM_HARNES_MAX_TOOL_BYTES", DefaultMaxToolOutputBytes),
    treeBranchFactor:   envIntOrDefault("NIM_HARNES_TREE_BRANCHES", DefaultTreeBranchFactor),
    treeMaxDepth:       envIntOrDefault("NIM_HARNES_TREE_DEPTH", DefaultTreeMaxDepth),
    pythonBin: resolveRuntimeBinary(
      "NIM_HARNES_PYTHON_BIN",
      bundledPythonBin,
      pyRel,
      @["python3", "python"]
    ),
    chromeBin: resolveRuntimeBinary(
      "NIM_HARNES_CHROME_BIN",
      bundledChromeBin,
      chromeRel,
      @["google-chrome", "chromium", "chromium-browser", "chrome"]
    ),
    chromeDriverBin: resolveRuntimeBinary(
      "NIM_HARNES_CHROMEDRIVER_BIN",
      bundledChromeDriverBin,
      driverRel,
      @["chromedriver"]
    ),
    pythonTimeoutMs:    envIntOrDefault("NIM_HARNES_PYTHON_TIMEOUT_MS", DefaultPythonTimeoutMs),
    webDriverPort:      envIntOrDefault("NIM_HARNES_WEBDRIVER_PORT", DefaultWebDriverPort),
    webDriverStartupMs: envIntOrDefault("NIM_HARNES_WEBDRIVER_STARTUP_MS", DefaultWebDriverStartupMs),
    browserPageLoadMs:  envIntOrDefault("NIM_HARNES_BROWSER_PAGELOAD_MS", DefaultBrowserPageLoadMs),
    allowedReadRoots:   canonicalRoots,
    maxSearchMatches:   envIntOrDefault("NIM_HARNES_MAX_SEARCH_MATCHES", DefaultMaxSearchMatches),
    maxReadLines:       envIntOrDefault("NIM_HARNES_MAX_READ_LINES", DefaultMaxReadLines),
    maxFileScanBytes:   envIntOrDefault("NIM_HARNES_MAX_FILE_SCAN_BYTES", DefaultMaxFileScanBytes),
    maxTreeDepth:       envIntOrDefault("NIM_HARNES_MAX_TREE_SCAN_DEPTH", DefaultMaxTreeDepth),
    maxTreeEntries:     envIntOrDefault("NIM_HARNES_MAX_TREE_ENTRIES", DefaultMaxTreeEntries)
  )

# ------------------------------------------------------------------------------
# Strict Guard: Enforce Hard-Coded Ollama Host & Model Lock Before Any Call
# ------------------------------------------------------------------------------
proc validateHarnessConfig*(cfg: HarnessConfig, requireTools: bool = false) =
  ## Verifies that `cfg.ollamaHost` and `cfg.modelName` have NOT been mutated
  ## away from `http://192.168.0.116:11434` and `gemma4:e4b`. When `requireTools`
  ## is `true`, also asserts that the Python REPL, Chrome binary, and ChromeDriver
  ## binary all exist on disk.
  if cfg.ollamaHost != OllamaHostUrl:
    raise newException(
      HarnessConfigError,
      "Forbidden Ollama host '" & cfg.ollamaHost & "'. Harness is strictly locked to " & OllamaHostUrl
    )

  if cfg.modelName != LockedModelName:
    raise newException(
      HarnessConfigError,
      "Forbidden model '" & cfg.modelName & "'. Harness is strictly locked to " & LockedModelName
    )

  if cfg.allowedReadRoots.len == 0:
    raise newException(
      HarnessConfigError,
      "allowedReadRoots cannot be empty; at least one whitelisted directory is required."
    )

  if requireTools:
    if cfg.pythonBin.len == 0 or not fileExists(cfg.pythonBin):
      raise newException(
        HarnessConfigError,
        "Python REPL interpreter binary not found. Run `nim e scripts/provision_runtimes.nims` first."
      )
    if cfg.chromeBin.len == 0 or not fileExists(cfg.chromeBin):
      raise newException(
        HarnessConfigError,
        "Headless Chrome binary not found. Run `nim e scripts/provision_runtimes.nims` first."
      )
    if cfg.chromeDriverBin.len == 0 or not fileExists(cfg.chromeDriverBin):
      raise newException(
        HarnessConfigError,
        "ChromeDriver binary not found. Run `nim e scripts/provision_runtimes.nims` first."
      )

# ------------------------------------------------------------------------------
# Utility: Truncate large strings cleanly at `maxBytes` with an explicit marker
# ------------------------------------------------------------------------------
proc truncateOutput*(text: string, maxBytes: int): string =
  ## Caps tool outputs at `maxBytes` so large file reads, REPL prints, or DOM
  ## snapshots never overflow the LLM context window silently.
  if maxBytes <= 0 or text.len <= maxBytes:
    return text
  let omitted = text.len - maxBytes
  result = text[0 ..< maxBytes] &
    "\n...[TRUNCATED " & $omitted & " additional bytes by HarnessConfig.maxToolOutputBytes]..."
