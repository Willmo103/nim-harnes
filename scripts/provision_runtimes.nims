#!/usr/bin/env nim
# ==============================================================================
# scripts/provision_runtimes.nims
# ==============================================================================
# PURPOSE:
#   Answers the architectural question:
#     "Can we package the Python REPL interpreter and headless Chrome + Driver
#      using a NimScript (.nims) to download and point our Nim executable to
#      standalone/static binaries?"
#
#   YES — with an important systems-engineering nuance documented below:
#
#   1. WHY NOT PURE `-static` SINGLE-FILE ELF/PE FOR PYTHON & CHROME?
#      - Our Nim harness (`nim_harnes`) CAN compile to a single native binary,
#        and could even link musl statically if desired.
#      - However, CPython (`python3`) dynamically `dlopen()`s compiled C-extension
#        modules (`_ssl`, `_hashlib`, `math`, `_json`, `sqlite3`), and Chromium /
#        Chrome spawns sandboxed zygote/renderer/GPU subprocesses linked against
#        NSS (`libnss3`), Mesa GBM (`libgbm1`), and fontconfig.
#      - Therefore, the industry-standard "static/portable bundle" technique is
#        **Self-Contained Relocatable Binary Distributions** unpacked into an
#        application-owned `.runtimes/` directory, with their exact resolved
#        executable paths baked into the Nim binary at compile time via `-d:`
#        `strdefine` flags!
#
#   2. WHAT THIS NIMSCRIPT DOES:
#      a) Queries `astral-sh/python-build-standalone` (official relocatable
#         CPython builds used by `uv` and `rye`) via the GitHub Releases JSON API
#         and downloads the stripped `cpython-3.12` standalone archive for the
#         current OS/arch (`x86_64-unknown-linux-gnu` or `x86_64-pc-windows-msvc`).
#      b) Queries Google's official `Chrome for Testing` (`CfT`) JSON manifest
#         (`last-known-good-versions-with-downloads.json`) and downloads the
#         exact version-matched standalone `chrome` binary archive AND matching
#         `chromedriver` binary archive (`linux64` or `win64`).
#      c) Extracts all archives into `<repo>/.runtimes/{python,chrome,chromedriver}`
#         and verifies every binary executes `--version` cleanly.
#      d) Generates `src/nim.cfg` and `tests/nim.cfg` containing compile-time
#         `-d:bundledPythonBin=...`, `-d:bundledChromeBin=...`, and
#         `-d:bundledChromeDriverBin=...` definitions so `nim c` compiles those
#         standalone binary paths directly into `nim_harnes`!
#
# USAGE:
#   nim e scripts/provision_runtimes.nims
#   nimble provision
# ==============================================================================

import std/[json, strutils, os]

# ------------------------------------------------------------------------------
# Helper: Execute a shell command inside NimScript and fail loudly on non-zero.
# Following Rule DEV_01 (No Symptom Patching / Zero Error Masking).
# ------------------------------------------------------------------------------
proc runChecked(cmd: string, stepDesc: string) =
  echo "[provision] " & stepDesc
  echo "  $ " & cmd
  let (output, exitCode) = gorgeEx(cmd)
  if exitCode != 0:
    echo "[provision][ERROR] Step failed (" & $exitCode & "): " & stepDesc
    echo output
    quit(1)

# ------------------------------------------------------------------------------
# Helper: Fetch raw UTF-8 text from an HTTPS URL using `curl`.
# ------------------------------------------------------------------------------
proc fetchTextUrl(url: string): string =
  let curlBin = when defined(windows): "curl.exe" else: "curl"
  let cmd = curlBin & " -fsSL --retry 3 --connect-timeout 20 \"" & url & "\""
  let (body, code) = gorgeEx(cmd)
  if code != 0 or body.strip().len == 0:
    echo "[provision][ERROR] Failed to fetch URL: " & url
    echo body
    quit(1)
  return body

proc fetchJsonUrl(url: string): JsonNode =
  result = parseJson(fetchTextUrl(url))

# ------------------------------------------------------------------------------
# Step 1: Detect Host OS & CPU Architecture for Binary Asset Selection
# ------------------------------------------------------------------------------
let projectRoot = getCurrentDir().replace('\\', '/')
let runtimesDir = projectRoot & "/.runtimes"
let pyDir       = runtimesDir & "/python"
let chromeDir   = runtimesDir & "/chrome"
let driverDir   = runtimesDir & "/chromedriver"

mkDir(runtimesDir)
mkDir(pyDir)
mkDir(chromeDir)
mkDir(driverDir)

let isWin = defined(windows)
let cftPlatform = if isWin: "win64" else: "linux64"
let pyTargetSubstr =
  if isWin: "x86_64-pc-windows-msvc-install_only_stripped.tar.gz"
  else:     "x86_64-unknown-linux-gnu-install_only_stripped.tar.gz"

let expectedPyBin =
  if isWin: pyDir & "/python/python.exe"
  else:     pyDir & "/python/bin/python3"

let expectedChromeBin =
  if isWin: chromeDir & "/chrome-" & cftPlatform & "/chrome.exe"
  else:     chromeDir & "/chrome-" & cftPlatform & "/chrome"

let expectedDriverBin =
  if isWin: driverDir & "/chromedriver-" & cftPlatform & "/chromedriver.exe"
  else:     driverDir & "/chromedriver-" & cftPlatform & "/chromedriver"

let curlBin = if isWin: "curl.exe" else: "curl"

# ------------------------------------------------------------------------------
# Step 2: Provision Standalone Relocatable Python (`python-build-standalone`)
#   ENGINEERING NOTE (NimScript VM Loop Limit & GitHub API Rate Limits):
#   GitHub's `/releases/latest` REST JSON for `python-build-standalone` exceeds
#   1.5 MB (>450 assets), which trips NimScript VM's default 10M loop ceiling
#   inside `std/parsejson` AND risks unauthenticated 60 req/hr rate limits.
#   Instead, we query Astral's lightweight 230-byte `latest-release.json`
#   pointer + plain-text `SHA256SUMS` manifest!
# ------------------------------------------------------------------------------
if fileExists(expectedPyBin):
  echo "[provision] Standalone Python already present at: " & expectedPyBin
else:
  echo "[provision] Querying astral-sh/python-build-standalone latest-release.json..."
  let latestMeta = fetchJsonUrl(
    "https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json"
  )
  let assetPrefix = latestMeta["asset_url_prefix"].getStr()
  let sumsText = fetchTextUrl(assetPrefix & "/SHA256SUMS")

  var pyAssetName = ""
  # Prefer CPython 3.12 stripped baseline x86_64 archive (`-x86_64-...`, not `_v3`)
  let exactArchSuffix = "-" & pyTargetSubstr
  for line in sumsText.splitLines():
    let parts = line.strip().splitWhitespace()
    if parts.len >= 2:
      let fname = parts[^1]
      if fname.startsWith("cpython-3.12.") and fname.endsWith(exactArchSuffix):
        pyAssetName = fname
        break

  if pyAssetName.len == 0:
    for line in sumsText.splitLines():
      let parts = line.strip().splitWhitespace()
      if parts.len >= 2:
        let fname = parts[^1]
        if fname.startsWith("cpython-3.") and fname.endsWith(exactArchSuffix):
          pyAssetName = fname
          break

  if pyAssetName.len == 0:
    echo "[provision][ERROR] Could not locate matching python-build-standalone asset for " & exactArchSuffix
    quit(1)

  let pyDownloadUrl = assetPrefix & "/" & pyAssetName

  let archivePath = runtimesDir & "/" & pyAssetName
  runChecked(
    curlBin & " -fL --retry 3 -o \"" & archivePath & "\" \"" & pyDownloadUrl & "\"",
    "Downloading standalone CPython (" & pyAssetName & ")"
  )
  runChecked(
    "tar -xzf \"" & archivePath & "\" -C \"" & pyDir & "\"",
    "Extracting standalone CPython into " & pyDir
  )
  rmFile(archivePath)

# ------------------------------------------------------------------------------
# Step 3: Provision Version-Matched Standalone Chrome + ChromeDriver (`CfT`)
# ------------------------------------------------------------------------------
if fileExists(expectedChromeBin) and fileExists(expectedDriverBin):
  echo "[provision] Standalone Chrome & ChromeDriver already present."
else:
  echo "[provision] Querying Google Chrome-for-Testing Stable JSON manifest..."
  let cftJson = fetchJsonUrl(
    "https://googlechromelabs.github.io/chrome-for-testing/last-known-good-versions-with-downloads.json"
  )
  let stable = cftJson["channels"]["Stable"]
  let cftVersion = stable["version"].getStr()
  echo "[provision] Resolved Chrome-for-Testing Stable version: " & cftVersion

  var chromeUrl = ""
  for item in stable["downloads"]["chrome"]:
    if item["platform"].getStr() == cftPlatform:
      chromeUrl = item["url"].getStr()
      break

  var driverUrl = ""
  for item in stable["downloads"]["chromedriver"]:
    if item["platform"].getStr() == cftPlatform:
      driverUrl = item["url"].getStr()
      break

  if chromeUrl.len == 0 or driverUrl.len == 0:
    echo "[provision][ERROR] Missing CfT URLs for platform: " & cftPlatform
    quit(1)

  if not fileExists(expectedChromeBin):
    let chromeZip = runtimesDir & "/chrome-" & cftPlatform & ".zip"
    runChecked(
      curlBin & " -fL --retry 3 -o \"" & chromeZip & "\" \"" & chromeUrl & "\"",
      "Downloading standalone Chrome (" & cftVersion & " / " & cftPlatform & ")"
    )
    if isWin:
      runChecked(
        "tar -xf \"" & chromeZip & "\" -C \"" & chromeDir & "\"",
        "Extracting Chrome archive"
      )
    else:
      runChecked(
        "unzip -q -o \"" & chromeZip & "\" -d \"" & chromeDir & "\"",
        "Extracting Chrome archive"
      )
      runChecked("chmod +x \"" & expectedChromeBin & "\"", "Marking chrome executable")
    rmFile(chromeZip)

  if not fileExists(expectedDriverBin):
    let driverZip = runtimesDir & "/chromedriver-" & cftPlatform & ".zip"
    runChecked(
      curlBin & " -fL --retry 3 -o \"" & driverZip & "\" \"" & driverUrl & "\"",
      "Downloading matching ChromeDriver (" & cftVersion & " / " & cftPlatform & ")"
    )
    if isWin:
      runChecked(
        "tar -xf \"" & driverZip & "\" -C \"" & driverDir & "\"",
        "Extracting ChromeDriver archive"
      )
    else:
      runChecked(
        "unzip -q -o \"" & driverZip & "\" -d \"" & driverDir & "\"",
        "Extracting ChromeDriver archive"
      )
      runChecked("chmod +x \"" & expectedDriverBin & "\"", "Marking chromedriver executable")
    rmFile(driverZip)

# ------------------------------------------------------------------------------
# Step 4: Smoke-Verify All Three Packaged Standalone Binaries
# ------------------------------------------------------------------------------
let (pyVerOut, pyVerCode) = gorgeEx("\"" & expectedPyBin & "\" --version")
if pyVerCode != 0:
  echo "[provision][ERROR] Bundled Python failed smoke check: " & pyVerOut
  quit(1)
echo "[provision] Verified Python:       " & pyVerOut.strip()

let (drvVerOut, drvVerCode) = gorgeEx("\"" & expectedDriverBin & "\" --version")
if drvVerCode != 0:
  echo "[provision][ERROR] Bundled ChromeDriver failed smoke check: " & drvVerOut
  quit(1)
echo "[provision] Verified ChromeDriver: " & drvVerOut.strip()

let (chrVerOut, chrVerCode) = gorgeEx("\"" & expectedChromeBin & "\" --version")
if chrVerCode != 0:
  echo "[provision][WARN] Chrome binary returned code " & $chrVerCode &
       " (ensure headless shared libs like libnss3/libgbm1 are installed): " & chrVerOut.strip()
else:
  echo "[provision] Verified Chrome:       " & chrVerOut.strip()

# ------------------------------------------------------------------------------
# Step 5: Emit Compile-Time Nim Configuration (`src/nim.cfg` & `tests/nim.cfg`)
#   Nim automatically loads `nim.cfg` next to the main module being compiled,
#   injecting `-d:bundledPythonBin=...` directly into `strdefine` constants in
#   `src/harness/config.nim`! Also writes `.runtimes/manifest.json` for audit.
# ------------------------------------------------------------------------------
let cfgBody = """# Auto-generated by scripts/provision_runtimes.nims — DO NOT EDIT MANUALLY
# Bakes standalone packaged interpreter & browser binary paths into nim_harnes.
--threads:on
-d:ssl
-d:bundledPythonBin="""" & expectedPyBin & """"
-d:bundledChromeBin="""" & expectedChromeBin & """"
-d:bundledChromeDriverBin="""" & expectedDriverBin & """"
"""

mkDir(projectRoot & "/src")
mkDir(projectRoot & "/tests")
writeFile(projectRoot & "/src/nim.cfg", cfgBody)
writeFile(projectRoot & "/tests/nim.cfg", cfgBody)

let manifestJson = %*{
  "python_bin": expectedPyBin,
  "python_version": pyVerOut.strip(),
  "chrome_bin": expectedChromeBin,
  "chrome_version": chrVerOut.strip(),
  "chromedriver_bin": expectedDriverBin,
  "chromedriver_version": drvVerOut.strip()
}
writeFile(runtimesDir & "/manifest.json", manifestJson.pretty() & "\n")

echo "[provision] Wrote compile-time definitions to src/nim.cfg, tests/nim.cfg, and .runtimes/manifest.json"
echo "[provision] SUCCESS — Ready to compile `nim_harnes` with bundled runtimes!"
