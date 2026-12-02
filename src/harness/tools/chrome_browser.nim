# ==============================================================================
# src/harness/tools/chrome_browser.nim
# ==============================================================================
# Live Coding Tool #2: Headless Chrome + ChromeDriver W3C WebDriver Tool
# (`chrome_browser`).
#
# ZERO-WRAPPER ARCHITECTURE:
#   Instead of shelling out to Python Selenium or Node Playwright, `nim_harnes`
#   speaks the **W3C WebDriver HTTP REST Wire Protocol** (`RFC / W3C Rec`)
#   DIRECTLY from native Nim (`std/httpclient`) to our packaged `chromedriver`
#   binary, which in turn launches and controls our packaged standalone `chrome`
#   binary (`--headless=new`) over DevTools Pipe/Port!
#
#   Supported W3C WebDriver Endpoints Used Here:
#     - `GET    /status`                        -> Readiness probe on startup
#     - `POST   /session`                       -> Launch headless Chrome session
#     - `POST   /session/{id}/timeouts`         -> Configure pageLoad & script limits
#     - `POST   /session/{id}/url`              -> Navigate to URL (`http://`, `data:`, `file://`)
#     - `GET    /session/{id}/url`              -> Read current location URL
#     - `GET    /session/{id}/title`            -> Read rendered `<title>`
#     - `GET    /session/{id}/source`           -> Read post-JS DOM HTML source
#     - `POST   /session/{id}/execute/sync`     -> Execute JavaScript in Chrome V8
#     - `DELETE /session/{id}`                  -> Cleanly close headless Chrome
#
# DOCKER ISOLATION COMPATIBILITY:
#   Automatically passes `--headless=new`, `--no-sandbox`, `--disable-gpu`, and
#   `--disable-dev-shm-usage` so Chrome runs reliably inside unprivileged Linux
#   Docker containers with default 64 MiB `/dev/shm` mounts.
# ==============================================================================

import std/[os, osproc, httpclient, json, monotimes, times, strutils]
import ../[config, types]

type
  ChromeDriverError* = object of CatchableError
    ## Raised when `chromedriver` or headless `chrome` fails startup or W3C RPC.

  ChromeBrowserSession* = ref object
    ## Manages a live `chromedriver` daemon and active W3C headless Chrome session.
    cfg*: HarnessConfig
    driverProcess*: Process
    baseUrl*: string
    sessionId*: string
    started*: bool

# ------------------------------------------------------------------------------
# Internal Helper: Issue JSON HTTP Request to Local `chromedriver` Loopback
# ------------------------------------------------------------------------------
proc wdRequest(
  browser: ChromeBrowserSession,
  httpMethod: HttpMethod,
  path: string,
  payload: JsonNode = nil
): JsonNode =
  var client = newHttpClient(timeout = browser.cfg.browserPageLoadMs + 5_000)
  defer: client.close()
  client.headers = newHttpHeaders({"Content-Type": "application/json; charset=utf-8"})

  let bodyStr = if payload != nil: $payload else: ""
  let resp = client.request(browser.baseUrl & path, httpMethod = httpMethod, body = bodyStr)
  let parsed =
    if resp.body.strip().len > 0: parseJson(resp.body)
    else: newJObject()

  if resp.code != Http200:
    let errMsg = parsed{"value", "message"}.getStr(resp.body)
    raise newException(
      ChromeDriverError,
      "WebDriver HTTP " & $resp.code & " on " & path & ": " & errMsg
    )
  return parsed

# ------------------------------------------------------------------------------
# Lifecycle: Spawn `chromedriver` Daemon & Open Headless Chrome W3C Session
# ------------------------------------------------------------------------------
proc ensureStarted*(browser: ChromeBrowserSession) =
  if browser.started and browser.sessionId.len > 0 and
     browser.driverProcess != nil and browser.driverProcess.running():
    return

  if browser.cfg.chromeDriverBin.len == 0 or not fileExists(browser.cfg.chromeDriverBin):
    raise newException(
      ChromeDriverError,
      "ChromeDriver binary missing ('" & browser.cfg.chromeDriverBin &
      "'). Run `nim e scripts/provision_runtimes.nims`."
    )
  if browser.cfg.chromeBin.len == 0 or not fileExists(browser.cfg.chromeBin):
    raise newException(
      ChromeDriverError,
      "Chrome binary missing ('" & browser.cfg.chromeBin &
      "'). Run `nim e scripts/provision_runtimes.nims`."
    )

  browser.baseUrl = "http://127.0.0.1:" & $browser.cfg.webDriverPort

  # 1. Start `chromedriver` daemon if not already running
  if browser.driverProcess == nil or not browser.driverProcess.running():
    browser.driverProcess = startProcess(
      command = browser.cfg.chromeDriverBin,
      args = @[
        "--port=" & $browser.cfg.webDriverPort,
        "--silent"
      ],
      options = {poStdErrToStdOut}
    )

    # Poll `GET /status` until ChromeDriver reports `"ready": true`
    let deadline = getMonoTime() + initDuration(milliseconds = browser.cfg.webDriverStartupMs)
    var ready = false
    while getMonoTime() < deadline:
      try:
        let st = browser.wdRequest(HttpGet, "/status")
        if st{"value", "ready"}.getBool(false):
          ready = true
          break
      except CatchableError:
        discard
      sleep(120)

    if not ready:
      raise newException(
        ChromeDriverError,
        "Timed out waiting for chromedriver to become ready on " & browser.baseUrl
      )

  # 2. Create W3C WebDriver Session bound to our packaged standalone Chrome binary
  let sessionCaps = %*{
    "capabilities": {
      "alwaysMatch": {
        "browserName": "chrome",
        "goog:chromeOptions": {
          "binary": browser.cfg.chromeBin,
          "args": [
            "--headless=new",
            "--no-sandbox",
            "--disable-setuid-sandbox",
            "--disable-dev-shm-usage",
            "--disable-gpu",
            "--no-first-run",
            "--no-default-browser-check",
            "--window-size=1280,900"
          ]
        }
      }
    }
  }

  let sessResp = browser.wdRequest(HttpPost, "/session", sessionCaps)
  browser.sessionId = sessResp{"value", "sessionId"}.getStr("")
  if browser.sessionId.len == 0:
    raise newException(ChromeDriverError, "ChromeDriver returned empty sessionId: " & $sessResp)

  # 3. Configure deterministic W3C pageLoad and script timeouts
  discard browser.wdRequest(
    HttpPost,
    "/session/" & browser.sessionId & "/timeouts",
    %*{
      "pageLoad": browser.cfg.browserPageLoadMs,
      "script": browser.cfg.browserPageLoadMs,
      "implicit": 1000
    }
  )
  browser.started = true

proc newChromeBrowserSession*(cfg: HarnessConfig, lazyStart: bool = true): ChromeBrowserSession =
  ## Constructs a `ChromeBrowserSession`. By default (`lazyStart = true`), Chrome
  ## only launches on the first `chrome_browser` tool call so tasks that don't
  ## touch the browser pay zero browser startup overhead.
  result = ChromeBrowserSession(
    cfg: cfg,
    driverProcess: nil,
    baseUrl: "http://127.0.0.1:" & $cfg.webDriverPort,
    sessionId: "",
    started: false
  )
  if not lazyStart:
    result.ensureStarted()

proc close*(browser: ChromeBrowserSession) =
  ## Closes the active headless Chrome W3C session AND terminates `chromedriver`.
  if browser == nil:
    return
  if browser.sessionId.len > 0:
    try:
      discard browser.wdRequest(HttpDelete, "/session/" & browser.sessionId)
    except CatchableError:
      discard
    browser.sessionId = ""

  if browser.driverProcess != nil:
    try:
      if browser.driverProcess.running():
        browser.driverProcess.kill()
        discard browser.driverProcess.waitForExit(timeout = 1500)
      browser.driverProcess.close()
    except CatchableError:
      discard
    browser.driverProcess = nil
  browser.started = false

# ------------------------------------------------------------------------------
# Synchronous JavaScript Helper Inside Active Chrome Page
# ------------------------------------------------------------------------------
proc evalJsInternal(browser: ChromeBrowserSession, jsBody: string): JsonNode =
  let scriptToRun =
    if jsBody.strip().startsWith("return ") or jsBody.contains("; return ") or jsBody.contains("\nreturn "):
      jsBody
    else:
      "return (" & jsBody & ");"

  let resp = browser.wdRequest(
    HttpPost,
    "/session/" & browser.sessionId & "/execute/sync",
    %*{
      "script": scriptToRun,
      "args": []
    }
  )
  return resp{"value"}

# ------------------------------------------------------------------------------
# Unified Tool Executor (`navigate`, `eval_js`, `extract_text`, `page_source`)
# ------------------------------------------------------------------------------
proc executeChromeAction*(
  browser: ChromeBrowserSession,
  args: JsonNode,
  callId: string = ""
): ToolExecutionResult =
  ## Dispatches a `chrome_browser` tool call from `gemma4:e4b`.
  let t0 = getMonoTime()
  let action   = args{"action"}.getStr("navigate").toLowerAscii().strip()
  let url      = args{"url"}.getStr("").strip()
  let script   = args{"script"}.getStr("").strip()
  let selector = args{"selector"}.getStr("").strip()

  try:
    browser.ensureStarted()

    # Optional navigation step if `url` is supplied on ANY action
    if url.len > 0:
      discard browser.wdRequest(
        HttpPost,
        "/session/" & browser.sessionId & "/url",
        %*{"url": url}
      )
      # Allow synchronous/microtask DOM initializers (`DOMContentLoaded`/`onload`) to settle
      sleep(150)

    var outText = ""
    case action
    of "navigate":
      if url.len == 0:
        raise newException(ChromeDriverError, "`action='navigate'` requires a non-empty `url` parameter.")
      let curUrl = browser.wdRequest(HttpGet, "/session/" & browser.sessionId & "/url"){"value"}.getStr("")
      let title  = browser.wdRequest(HttpGet, "/session/" & browser.sessionId & "/title"){"value"}.getStr("")
      let bodyTextNode = browser.evalJsInternal(
        "return document.body ? document.body.innerText : document.documentElement.innerText;"
      )
      outText = "URL: " & curUrl & "\nTITLE: " & title & "\nRENDERED_TEXT:\n" & bodyTextNode.getStr("")

    of "eval_js":
      if script.len == 0:
        raise newException(ChromeDriverError, "`action='eval_js'` requires a non-empty `script` parameter.")
      let valNode = browser.evalJsInternal(script)
      let renderedVal =
        if valNode == nil or valNode.kind == JNull: "null"
        elif valNode.kind == JString: valNode.getStr()
        else: $valNode
      outText = "JS_RESULT:\n" & renderedVal

    of "extract_text":
      let jsSelectorQuery =
        if selector.len > 0:
          "return Array.from(document.querySelectorAll(" & $(%selector) & ")).map(el => el.innerText.trim()).join('\\n');"
        else:
          "return document.body ? document.body.innerText : '';"
      let valNode = browser.evalJsInternal(jsSelectorQuery)
      outText = "EXTRACTED_TEXT:\n" & valNode.getStr("")

    of "page_source":
      let srcNode = browser.wdRequest(HttpGet, "/session/" & browser.sessionId & "/source")
      outText = "PAGE_SOURCE:\n" & srcNode{"value"}.getStr("")

    else:
      raise newException(
        ChromeDriverError,
        "Unsupported `action`: '" & action & "'. Valid actions: navigate, eval_js, extract_text, page_source."
      )

    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "chrome_browser",
      callId: callId,
      ok: true,
      output: truncateOutput(outText, browser.cfg.maxToolOutputBytes),
      durationMs: dur
    )
  except CatchableError as exc:
    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "chrome_browser",
      callId: callId,
      ok: false,
      output: "ChromeDriverError: " & exc.msg,
      durationMs: dur
    )

# ------------------------------------------------------------------------------
# Tool Schema Definition Advertised to `gemma4:e4b`
# ------------------------------------------------------------------------------
proc chromeBrowserToolDef*(): ToolDefinition =
  ToolDefinition(
    name: "chrome_browser",
    description:
      "Control a real headless Chrome browser via native W3C WebDriver. " &
      "Executes client-side JavaScript and renders live DOM trees. " &
      "Supported actions: 'navigate' (open `url` and return title + rendered visible text), " &
      "'eval_js' (optionally navigate to `url`, then run JS `script` in Chrome V8 and return value), " &
      "'extract_text' (extract rendered text matching CSS `selector` or full body), " &
      "'page_source' (return live DOM HTML).",
    parametersSchema: %*{
      "type": "object",
      "properties": {
        "action": {
          "type": "string",
          "enum": ["navigate", "eval_js", "extract_text", "page_source"],
          "description": "Browser operation to perform."
        },
        "url": {
          "type": "string",
          "description": "URL to open (e.g., 'http://127.0.0.1:18080/dashboard' or 'data:text/html,...'). Required for 'navigate', optional before other actions."
        },
        "script": {
          "type": "string",
          "description": "JavaScript expression or function body (using `return ...`) for 'eval_js'."
        },
        "selector": {
          "type": "string",
          "description": "Optional CSS selector (e.g., '#metric-card' or '.row') for 'extract_text'."
        }
      },
      "required": ["action"]
    }
  )
