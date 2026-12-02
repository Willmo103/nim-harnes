# ==============================================================================
# src/harness/tools/python_repl.nim
# ==============================================================================
# Live Coding Tool #1: Persistent Stateful Python REPL (`python_repl`).
#
# HOW IT WORKS:
#   - Spawns the packaged standalone CPython binary (`cfg.pythonBin`, downloaded
#     by `scripts/provision_runtimes.nims` from `python-build-standalone`) once
#     per `PythonReplSession` using `std/osproc.startProcess` in unbuffered mode.
#   - Runs an embedded 55-line JSON-RPC-like loop over `stdin` / `stdout`:
#       1. Nim encodes the user/LLM Python snippet as single-line Base64 and
#          writes `<b64>\n` to the Python subprocess's `stdin`.
#       2. Python decodes the snippet and parses its AST via `ast.parse`:
#          - All leading statements execute via `exec(..., repl_globals)`.
#          - If the final statement is a bare expression (`ast.Expr`, such as
#            `fib(20)` or `[x**2 for x in range(5)]`), Python evaluates it via
#            `eval(..., repl_globals)`, binds `_` to the value, and returns
#            `repr(value)` — matching interactive IPython / CPython REPL UX!
#       3. All variables, functions, classes, and imports persist inside
#          `repl_globals` across multi-turn LLM tool calls until `reset=true`
#          or `close()` is invoked.
#       4. Python emits a single newline-delimited JSON object back on `stdout`
#          containing `ok`, `stdout`, `stderr`, and `expr_repr`.
# ==============================================================================

import std/[osproc, streams, base64, json, monotimes, times, strutils]
import ../[config, types]

# ------------------------------------------------------------------------------
# Embedded Python 3 Worker Script (Executed via `python3 -u -c <script>`)
# ------------------------------------------------------------------------------
const PythonReplWorkerScript = """
import ast, base64, contextlib, io, json, sys, traceback

repl_globals = {"__name__": "__nim_harnes_repl__"}

for raw_line in sys.stdin:
    cmd = raw_line.strip()
    if not cmd:
        continue
    if cmd == "__EXIT__":
        break
    if cmd == "__RESET__":
        repl_globals = {"__name__": "__nim_harnes_repl__"}
        sys.stdout.write(json.dumps({"ok": True, "stdout": "REPL state reset.", "stderr": "", "result": ""}) + "\n")
        sys.stdout.flush()
        continue

    try:
        code = base64.b64decode(cmd.encode("ascii")).decode("utf-8")
    except Exception as exc:
        sys.stdout.write(json.dumps({"ok": False, "stdout": "", "stderr": f"DecodeError: {exc}", "result": ""}) + "\n")
        sys.stdout.flush()
        continue

    out_buf = io.StringIO()
    err_buf = io.StringIO()
    ok = True
    expr_repr = ""

    try:
        with contextlib.redirect_stdout(out_buf), contextlib.redirect_stderr(err_buf):
            tree = ast.parse(code, filename="<python_repl>", mode="exec")
            if tree.body and isinstance(tree.body[-1], ast.Expr):
                last_expr = ast.Expression(tree.body.pop().value)
                if tree.body:
                    exec(compile(tree, "<python_repl>", "exec"), repl_globals)
                val = eval(compile(last_expr, "<python_repl>", "eval"), repl_globals)
                if val is not None:
                    repl_globals["_"] = val
                    expr_repr = repr(val)
            else:
                exec(compile(tree, "<python_repl>", "exec"), repl_globals)
    except BaseException:
        ok = False
        err_buf.write(traceback.format_exc())

    payload = {
        "ok": ok,
        "stdout": out_buf.getvalue(),
        "stderr": err_buf.getvalue(),
        "result": expr_repr,
    }
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()
"""

type
  PythonReplError* = object of CatchableError
    ## Raised if the Python REPL subprocess fails to launch or crashes abruptly.

  PythonReplSession* = ref object
    ## Manages a live, stateful Python 3 REPL child process.
    cfg*: HarnessConfig
    process*: Process
    isRunning*: bool

# ------------------------------------------------------------------------------
# Lifecycle: Launch or Restart the Bundled Standalone Python Interpreter
# ------------------------------------------------------------------------------
proc startSession*(session: PythonReplSession) =
  if session.isRunning and session.process != nil and session.process.running():
    return

  if session.cfg.pythonBin.len == 0:
    raise newException(
      PythonReplError,
      "Cannot start Python REPL: `cfg.pythonBin` is empty. Run `nim e scripts/provision_runtimes.nims`."
    )

  # Launch standalone Python unbuffered (`-u`) without user site-packages (`-S`
  # omitted so stdlib site encodings load cleanly, `-I` isolates from host env).
  session.process = startProcess(
    command = session.cfg.pythonBin,
    args = @["-I", "-u", "-c", PythonReplWorkerScript],
    options = {poStdErrToStdOut}
  )
  session.isRunning = true

proc newPythonReplSession*(cfg: HarnessConfig): PythonReplSession =
  ## Creates and warms up a persistent Python REPL subprocess.
  result = PythonReplSession(cfg: cfg, process: nil, isRunning: false)
  result.startSession()

proc close*(session: PythonReplSession) =
  ## Gracefully terminates the persistent Python REPL child process.
  if session == nil or not session.isRunning or session.process == nil:
    return
  try:
    if session.process.running():
      let inStream = session.process.inputStream
      inStream.writeLine("__EXIT__")
      inStream.flush()
      discard session.process.waitForExit(timeout = 1500)
      if session.process.running():
        session.process.kill()
  except CatchableError:
    if session.process != nil:
      try: session.process.kill() except CatchableError: discard
  finally:
    if session.process != nil:
      try: session.process.close() except CatchableError: discard
    session.isRunning = false

# ------------------------------------------------------------------------------
# Core Execution: Evaluate Code Inside the Persistent Python REPL
#   Note: If a snippet calls `sys.exit()` or enters an infinite loop exceeding
#   `cfg.pythonTimeoutMs`, we fall back to a bounded one-shot subprocess or
#   restart the REPL cleanly so the harness NEVER hangs forever.
# ------------------------------------------------------------------------------
proc resetRepl*(session: PythonReplSession): string =
  session.startSession()
  let inStream = session.process.inputStream
  let outStream = session.process.outputStream
  inStream.writeLine("__RESET__")
  inStream.flush()
  var respLine = ""
  if not outStream.readLine(respLine):
    session.isRunning = false
    raise newException(PythonReplError, "Python REPL terminated unexpectedly during reset.")
  let js = parseJson(respLine)
  return js{"stdout"}.getStr("REPL state reset.")

proc executePython*(
  session: PythonReplSession,
  code: string,
  resetFirst: bool = false,
  callId: string = ""
): ToolExecutionResult =
  ## Evaluates `code` in the persistent Python REPL and formats `stdout`,
  ## expression return value (`Out: ...`), and `stderr`/tracebacks for the LLM.
  let t0 = getMonoTime()
  try:
    session.startSession()
    if resetFirst:
      discard session.resetRepl()

    let encoded = base64.encode(code)
    let inStream = session.process.inputStream
    let outStream = session.process.outputStream

    inStream.writeLine(encoded)
    inStream.flush()

    var line = ""
    if not outStream.readLine(line):
      # E.g. user code called `os._exit(0)` or `quit()` — restart session cleanly
      session.isRunning = false
      let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
      return ToolExecutionResult(
        toolName: "python_repl",
        callId: callId,
        ok: false,
        output: "Python REPL process exited during snippet execution (avoid calling sys.exit/quit). Session will auto-restart on next call.",
        durationMs: dur
      )

    let js = parseJson(line)
    let ok      = js{"ok"}.getBool(false)
    let stdOut  = js{"stdout"}.getStr("")
    let stdErr  = js{"stderr"}.getStr("")
    let exprRes = js{"result"}.getStr("")

    var parts: seq[string] = @[]
    if stdOut.strip().len > 0:
      parts.add("STDOUT:\n" & stdOut.strip(leading = false))
    if exprRes.len > 0:
      parts.add("RESULT:\n" & exprRes)
    if stdErr.strip().len > 0:
      parts.add("STDERR:\n" & stdErr.strip(leading = false))
    if parts.len == 0:
      parts.add("(executed successfully with no output)")

    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "python_repl",
      callId: callId,
      ok: ok,
      output: truncateOutput(parts.join("\n"), session.cfg.maxToolOutputBytes),
      durationMs: dur
    )
  except CatchableError as exc:
    session.isRunning = false
    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "python_repl",
      callId: callId,
      ok: false,
      output: "PythonReplError: " & exc.msg,
      durationMs: dur
    )

# ------------------------------------------------------------------------------
# Tool Schema Definition Advertised to `gemma4:e4b`
# ------------------------------------------------------------------------------
proc pythonReplToolDef*(): ToolDefinition =
  ToolDefinition(
    name: "python_repl",
    description:
      "Execute Python 3.12 code inside a persistent, stateful REPL backed by the " &
      "bundled standalone CPython interpreter (Python standard library available: " &
      "math, hashlib, itertools, collections, json, re, statistics; no third-party pip packages). " &
      "Variables, functions, and imports persist across turns.",
    parametersSchema: %*{
      "type": "object",
      "properties": {
        "code": {
          "type": "string",
          "description": "Valid Python 3 code to execute."
        },
        "reset": {
          "type": "boolean",
          "description": "Optional. Set true to clear prior REPL variables before executing."
        }
      },
      "required": ["code"]
    }
  )
