# ==============================================================================
# src/harness/tools/registry.nim
# ==============================================================================
# Unified Live Coding Tool Registry & Stateful Session Lifecycle Manager.
#
# RESPONSIBILITIES:
#   1. Owns the stateful tool handles (`PythonReplSession` + `ChromeBrowserSession`)
#      for an agent session and guarantees clean `close()` teardown via `defer:`
#      even if an exception occurs mid-benchmark.
#   2. Publishes the JSON-Schema `ToolDefinition` array passed to Ollama's
#      `/api/chat` endpoint.
#   3. Dispatches incoming `ToolCallRequest` objects from `gemma4:e4b` to the
#      exact matching tool implementation and returns structured
#      `ToolExecutionResult` records with wall-clock timing.
# ==============================================================================

import std/[json, monotimes, times]
import ../[config, types]
import ./[python_repl, chrome_browser, readonly_search, tree_search]

type
  ToolRegistry* = ref object
    ## Bundle of live coding tools available to an agent execution session.
    cfg*: HarnessConfig
    pySession*: PythonReplSession
    browserSession*: ChromeBrowserSession
    enabledTools*: seq[string]

const AllToolNames* = @[
  "python_repl",
  "chrome_browser",
  "readonly_dir_search",
  "tree_search"
]

proc newToolRegistry*(
  cfg: HarnessConfig,
  enabledTools: seq[string] = AllToolNames
): ToolRegistry =
  ## Creates a lazy-initialized `ToolRegistry`. Neither Python nor Chrome spawns
  ## a child process until `gemma4:e4b` actually calls that tool (or an explicit
  ## `selftest` warms it up).
  result = ToolRegistry(
    cfg: cfg,
    pySession: PythonReplSession(cfg: cfg, process: nil, isRunning: false),
    browserSession: newChromeBrowserSession(cfg, lazyStart = true),
    enabledTools: enabledTools
  )

proc close*(reg: ToolRegistry) =
  ## Terminates any active `python3` or `chromedriver`/`chrome` child processes.
  if reg == nil:
    return
  if reg.pySession != nil:
    reg.pySession.close()
  if reg.browserSession != nil:
    reg.browserSession.close()

proc resetStatefulTools*(reg: ToolRegistry) =
  ## Clears Python REPL globals between independent benchmark tasks while keeping
  ## the warm interpreter process alive for sub-millisecond reuse.
  if reg != nil and reg.pySession != nil and reg.pySession.isRunning:
    try:
      discard reg.pySession.resetRepl()
    except CatchableError:
      reg.pySession.close()

proc toolDefinitions*(reg: ToolRegistry): seq[ToolDefinition] =
  ## Builds the exact JSON-Schema tool array advertised to `gemma4:e4b`.
  for name in reg.enabledTools:
    case name
    of "python_repl":
      result.add(pythonReplToolDef())
    of "chrome_browser":
      result.add(chromeBrowserToolDef())
    of "readonly_dir_search":
      result.add(readonlySearchToolDef(reg.cfg))
    of "tree_search":
      result.add(treeSearchToolDef(reg.cfg))
    else:
      discard

proc dispatchToolCall*(reg: ToolRegistry, call: ToolCallRequest): ToolExecutionResult =
  ## Executes a single `ToolCallRequest` emitted by `gemma4:e4b` and returns its
  ## bounded text output + status + execution duration.
  let t0 = getMonoTime()
  if call.name notin reg.enabledTools:
    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    return ToolExecutionResult(
      toolName: call.name,
      callId: call.id,
      ok: false,
      output: "Unknown or disabled tool '" & call.name & "'. Enabled tools: " & $reg.enabledTools,
      durationMs: dur
    )

  let args = if call.arguments != nil and call.arguments.kind == JObject:
    call.arguments
  else:
    newJObject()

  case call.name
  of "python_repl":
    let code = args{"code"}.getStr("")
    let resetFlag = args{"reset"}.getBool(false)
    return reg.pySession.executePython(code = code, resetFirst = resetFlag, callId = call.id)

  of "chrome_browser":
    return reg.browserSession.executeChromeAction(args = args, callId = call.id)

  of "readonly_dir_search":
    return executeReadonlySearch(cfg = reg.cfg, args = args, callId = call.id)

  of "tree_search":
    return executeTreeSearch(cfg = reg.cfg, args = args, callId = call.id)

  else:
    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    return ToolExecutionResult(
      toolName: call.name,
      callId: call.id,
      ok: false,
      output: "Unhandled tool '" & call.name & "'.",
      durationMs: dur
    )
