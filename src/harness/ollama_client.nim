# ==============================================================================
# src/harness/ollama_client.nim
# ==============================================================================
# Native Nim HTTP Client for Ollama (`http://192.168.0.116:11434`) & `gemma4:e4b`.
#
# SUBSTRATE ALIGNMENT NOTES (Verified live against Ollama on 192.168.0.116):
#   - Endpoint `POST /api/chat` with `"stream": false` returns a single JSON
#     object containing:
#       * `message.role`       : `"assistant"`
#       * `message.content`    : UTF-8 assistant reply string
#       * `message.thinking`   : reasoning trace when `"think": true`
#       * `message.tool_calls` : array of `{ "id": "call_...", "function": {
#                                  "index": 0, "name": "...", "arguments": {...}
#                                } }`
#       * `total_duration`, `load_duration`, `prompt_eval_duration`,
#         `eval_duration` (all reported in integer nanoseconds)
#       * `prompt_eval_count`, `eval_count` (integer token counts)
#   - When feeding tool results back to `gemma4:e4b`, Ollama expects messages of:
#       `{"role": "tool", "tool_name": "<name>", "tool_call_id": "<id>", "content": "..."}`
#   - Every call enforces `validateHarnessConfig(cfg)` BEFORE opening a socket,
#     guaranteeing that ONLY `gemma4:e4b` on `http://192.168.0.116:11434` is ever
#     queried.
# ==============================================================================

import std/[httpclient, json, monotimes, times, strutils]
import ./[config, types]

type
  OllamaApiError* = object of CatchableError
    ## Raised loudly on HTTP transport errors, non-200 status codes, missing
    ## `gemma4:e4b` model registration, or malformed JSON responses.

  OllamaPreflightInfo* = object
    ## Diagnostic metadata returned by `verifyOllamaEndpoint` during `preflight`.
    host*: string
    ollamaVersion*: string
    modelFound*: bool
    modelDigest*: string
    parameterSize*: string
    quantizationLevel*: string
    capabilities*: seq[string]

# ------------------------------------------------------------------------------
# Helper: Convert `ChatMessage` sequence into Ollama `/api/chat` JSON array
# ------------------------------------------------------------------------------
proc serializeMessages*(messages: openArray[ChatMessage]): JsonNode =
  result = newJArray()
  for msg in messages:
    var obj = %*{
      "role": $msg.role,
      "content": msg.content
    }
    if msg.role == crAssistant and msg.toolCalls.len > 0:
      var tcArr = newJArray()
      for idx, tc in msg.toolCalls:
        tcArr.add(%*{
          "id": tc.id,
          "function": {
            "index": idx,
            "name": tc.name,
            "arguments": tc.arguments
          }
        })
      obj["tool_calls"] = tcArr
    elif msg.role == crTool:
      if msg.toolName.len > 0:
        obj["tool_name"] = %msg.toolName
      if msg.toolCallId.len > 0:
        obj["tool_call_id"] = %msg.toolCallId
    result.add(obj)

# ------------------------------------------------------------------------------
# Helper: Convert `ToolDefinition` list into OpenAI/Ollama `tools` JSON array
# ------------------------------------------------------------------------------
proc serializeTools*(tools: openArray[ToolDefinition]): JsonNode =
  result = newJArray()
  for t in tools:
    result.add(%*{
      "type": "function",
      "function": {
        "name": t.name,
        "description": t.description,
        "parameters": t.parametersSchema
      }
    })

# ------------------------------------------------------------------------------
# Preflight Check: Verify `http://192.168.0.116:11434` & `gemma4:e4b` Presence
#    Note: If `gemma4:e4b` is not tagged yet on the server, checks whether
#   `gemma4:latest` (`8.0B` E4B digest) is present and automatically creates the
#   zero-copy `gemma4:e4b` tag via `/api/copy` so fresh hosts work seamlessly.
# ------------------------------------------------------------------------------
proc verifyOllamaEndpoint*(cfg: HarnessConfig): OllamaPreflightInfo =
  validateHarnessConfig(cfg)
  var client = newHttpClient(timeout = cfg.httpTimeoutMs)
  defer: client.close()
  client.headers = newHttpHeaders({"Content-Type": "application/json"})

  # 1. Query `/api/version`
  let verResp = client.request(cfg.ollamaHost & "/api/version", httpMethod = HttpGet)
  if verResp.code != Http200:
    raise newException(
      OllamaApiError,
      "Ollama /api/version failed with HTTP " & $verResp.code & ": " & verResp.body
    )
  let verJson = parseJson(verResp.body)
  result.host = cfg.ollamaHost
  result.ollamaVersion = verJson{"version"}.getStr("unknown")

  # 2. Query `/api/tags` to confirm `gemma4:e4b` is available
  let tagsResp = client.request(cfg.ollamaHost & "/api/tags", httpMethod = HttpGet)
  if tagsResp.code != Http200:
    raise newException(
      OllamaApiError,
      "Ollama /api/tags failed with HTTP " & $tagsResp.code & ": " & tagsResp.body
    )
  let tagsJson = parseJson(tagsResp.body)
  var hasE4b = false
  var hasGemma4Latest8B = false

  if tagsJson.hasKey("models") and tagsJson["models"].kind == JArray:
    for m in tagsJson["models"]:
      let mName = m{"name"}.getStr("")
      if mName == LockedModelName:
        hasE4b = true
        result.modelDigest = m{"digest"}.getStr("")
        result.parameterSize = m{"details", "parameter_size"}.getStr("")
        result.quantizationLevel = m{"details", "quantization_level"}.getStr("")
      elif mName == "gemma4:latest" and m{"details", "parameter_size"}.getStr("") == "8.0B":
        hasGemma4Latest8B = true

  # Zero-copy alias if server only has `gemma4:latest` (which IS Gemma 4 E4B 8.0B)
  if (not hasE4b) and hasGemma4Latest8B:
    let copyPayload = $(%*{
      "source": "gemma4:latest",
      "destination": LockedModelName
    })
    let copyResp = client.request(
      cfg.ollamaHost & "/api/copy",
      httpMethod = HttpPost,
      body = copyPayload
    )
    if copyResp.code == Http200:
      hasE4b = true

  if not hasE4b:
    raise newException(
      OllamaApiError,
      "Required model '" & LockedModelName & "' is not installed on " & cfg.ollamaHost &
      ". Install it with `ollama pull gemma4:e4b` on the Ollama host."
    )

  # 3. Query `/api/show` for exact capabilities & quantization details
  let showResp = client.request(
    cfg.ollamaHost & "/api/show",
    httpMethod = HttpPost,
    body = $(%*{"name": LockedModelName})
  )
  if showResp.code == Http200:
    let showJson = parseJson(showResp.body)
    if result.parameterSize.len == 0:
      result.parameterSize = showJson{"details", "parameter_size"}.getStr("")
    if result.quantizationLevel.len == 0:
      result.quantizationLevel = showJson{"details", "quantization_level"}.getStr("")
    if showJson.hasKey("capabilities") and showJson["capabilities"].kind == JArray:
      for cap in showJson["capabilities"]:
        result.capabilities.add(cap.getStr())

  result.modelFound = true

# ------------------------------------------------------------------------------
# Helper: Parse `/api/chat` JSON Response Body into `OllamaChatResponse`
#   Exported so `tests/test_harness.nim` directly regression-tests `tool_calls`
#   `JArray` parsing and nanosecond telemetry conversion.
# ------------------------------------------------------------------------------
proc parseChatResponseJson*(
  rawBody: string,
  fallbackModel: string,
  wallMs: float = 0.0
): OllamaChatResponse =
  let js = parseJson(rawBody)
  if js.hasKey("error"):
    raise newException(OllamaApiError, "Ollama error: " & js["error"].getStr())

  let msgNode = js{"message"}
  if msgNode == nil or msgNode.kind != JObject:
    raise newException(OllamaApiError, "Missing 'message' object in /api/chat response")

  var parsedMsg = ChatMessage(
    role: crAssistant,
    content: msgNode{"content"}.getStr(""),
    thinking: msgNode{"thinking"}.getStr("")
  )

  # NOTE: In Nim's `std/json`, `for a, b in jsonNode` invokes `pairs()` which
  # asserts `node.kind == JObject`. Always index `0 ..< tcNode.len` for `JArray`!
  let tcNode = msgNode{"tool_calls"}
  if tcNode != nil and tcNode.kind == JArray:
    for idx in 0 ..< tcNode.len:
      let item = tcNode[idx]
      let fnNode = item{"function"}
      if fnNode == nil or fnNode.kind != JObject:
        continue
      let rawId = item{"id"}.getStr("call_" & $idx)
      let fnName = fnNode{"name"}.getStr("")
      var fnArgs = fnNode{"arguments"}
      if fnArgs == nil:
        fnArgs = newJObject()
      elif fnArgs.kind == JString:
        try:
          fnArgs = parseJson(fnArgs.getStr())
        except JsonParsingError:
          fnArgs = %*{"raw": fnArgs.getStr()}

      parsedMsg.toolCalls.add(ToolCallRequest(
        id: rawId,
        name: fnName,
        arguments: fnArgs
      ))

  let totalNs      = js{"total_duration"}.getBiggestInt(0)
  let loadNs       = js{"load_duration"}.getBiggestInt(0)
  let promptEvalNs = js{"prompt_eval_duration"}.getBiggestInt(0)
  let evalNs       = js{"eval_duration"}.getBiggestInt(0)
  let promptTokens = js{"prompt_eval_count"}.getInt(0)
  let evalTokens   = js{"eval_count"}.getInt(0)

  let evalMs = float(evalNs) / 1_000_000.0
  let tokPerSec =
    if evalMs > 0.0 and evalTokens > 0:
      float(evalTokens) / (evalMs / 1000.0)
    else:
      0.0

  result = OllamaChatResponse(
    model: js{"model"}.getStr(fallbackModel),
    message: parsedMsg,
    done: js{"done"}.getBool(true),
    doneReason: js{"done_reason"}.getStr(""),
    metrics: OllamaTurnMetrics(
      httpWallMs:           wallMs,
      totalDurationMs:      float(totalNs) / 1_000_000.0,
      loadDurationMs:       float(loadNs) / 1_000_000.0,
      promptEvalCount:      promptTokens,
      promptEvalDurationMs: float(promptEvalNs) / 1_000_000.0,
      evalCount:            evalTokens,
      evalDurationMs:       evalMs,
      tokensPerSec:         tokPerSec
    )
  )

# ------------------------------------------------------------------------------
# Core Synchronous Chat & Tool-Calling Completion (`POST /api/chat`)
# ------------------------------------------------------------------------------
proc chatCompletion*(
  cfg: HarnessConfig,
  messages: openArray[ChatMessage],
  tools: openArray[ToolDefinition] = @[],
  temperatureOverride: float = -1.0
): OllamaChatResponse =
  ## Sends a conversation history + optional JSON-Schema tool definitions to
  ## `http://192.168.0.116:11434/api/chat` targeting ONLY `gemma4:e4b`.
  ## Captures both client wall-clock duration and server-side nanosecond prefill
  ## and decode timings.
  validateHarnessConfig(cfg)

  let effectiveTemp =
    if temperatureOverride >= 0.0: temperatureOverride
    else: cfg.temperature

  var reqBody = %*{
    "model": cfg.modelName,
    "stream": false,
    "think": cfg.enableThinking,
    "keep_alive": cfg.keepAlive,
    "messages": serializeMessages(messages),
    "options": {
      "temperature": effectiveTemp,
      "num_ctx": cfg.numCtx,
      "seed": 42
    }
  }
  if tools.len > 0:
    reqBody["tools"] = serializeTools(tools)

  var client = newHttpClient(timeout = cfg.httpTimeoutMs)
  defer: client.close()
  client.headers = newHttpHeaders({"Content-Type": "application/json"})

  let t0 = getMonoTime()
  let httpResp = client.request(
    cfg.ollamaHost & "/api/chat",
    httpMethod = HttpPost,
    body = $reqBody
  )
  let wallMs = float((getMonoTime() - t0).inMicroseconds) / 1000.0

  if httpResp.code != Http200:
    raise newException(
      OllamaApiError,
      "Ollama /api/chat failed with HTTP " & $httpResp.code & ": " & httpResp.body
    )

  result = parseChatResponseJson(httpResp.body, cfg.modelName, wallMs)
