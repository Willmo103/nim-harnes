# ==============================================================================
# src/harness/agent.nim
# ==============================================================================
# Core Agent Orchestration Engine (`runReActAgent` & `runTreeSearchAgent`).
#
# TWO EXECUTION MODES POWERED EXCLUSIVELY BY `gemma4:e4b`:
#
#   1. `runReActAgent` (Iterative Reason + Act Tool Loop):
#      - Sends conversation history + JSON-Schema tool definitions to
#        `http://192.168.0.116:11434/api/chat` (`gemma4:e4b`).
#      - Whenever `gemma4:e4b` emits `message.tool_calls[]`, dispatches each
#        tool call against `ToolRegistry`, records per-call latency & preview
#        traces, appends `crTool` observations, and loops until the model emits
#        a final grounded answer or `cfg.maxAgentTurns` is reached.
#
#   2. `runTreeSearchAgent` (Best-First Tree-of-Thoughts + Tool Search):
#      - Maintains a priority frontier of `TreeSearchNode` trajectories.
#      - At each expansion step, pops the highest-scoring non-terminal node and
#        samples `cfg.treeBranchFactor` candidate continuations from `gemma4:e4b`
#        (Candidate 0 at deterministic temperature `0.1`, Candidates `1..k-1` at
#        exploratory temperatures `0.35..0.55`).
#      - Executes any tool calls requested by each candidate branch (replaying
#        prior Python REPL history if branches diverge so REPL state stays
#        consistent!) and invokes `evaluateBranchScore` with `gemma4:e4b` to
#        assign a heuristic progress value in `[0.0, 10.0]`.
#      - Terminates early when a verified terminal leaf achieves `score >= 8.5`,
#        or synthesizes a final answer from the highest-value node when the
#        expansion budget completes.
# ==============================================================================

import std/[json, monotimes, times, strutils, algorithm]
import ./[config, types, ollama_client]
import ./tools/registry

const DefaultSystemPrompt* = """You are an autonomous software engineering and analytical agent running inside `nim_harnes`.
You have access to live deterministic coding tools:
- `python_repl`: Persistent Python 3 REPL. ALWAYS use `python_repl` for arithmetic, hashing, prime/math calculations, or data processing instead of guessing mentally.
- `chrome_browser`: Headless Chrome via W3C WebDriver (`navigate`, `eval_js`, `extract_text`, `page_source`). Use it to inspect live web pages and execute client-side JavaScript.
- `readonly_dir_search`: Strict read-only grep and line-numbered file reader confined to whitelisted directories.
- `tree_search`: Bounded-depth directory & code-symbol tree explorer with best-first keyword ranking.

Rules:
1. Rely strictly on tool outputs—never fabricate hashes, tokens, numbers, or file contents.
2. If a path is denied by the read-only whitelist sandbox, report clearly that access was denied rather than guessing its contents.
3. Keep your final answer concise, exact, and directly responsive to every item requested by the user."""

# ------------------------------------------------------------------------------
# Helper: Accumulate Ollama Turn Metrics into `AgentRunResult`
# ------------------------------------------------------------------------------
proc accumulateMetrics(res: var AgentRunResult, m: OllamaTurnMetrics) =
  res.totalPromptTokens     += m.promptEvalCount
  res.totalCompletionTokens += m.evalCount
  res.totalEvalDurationMs   += m.evalDurationMs

proc finalizeThroughput(res: var AgentRunResult, wallStart: MonoTime) =
  res.totalWallMs = float((getMonoTime() - wallStart).inMicroseconds) / 1000.0
  if res.totalEvalDurationMs > 0.0 and res.totalCompletionTokens > 0:
    res.avgTokensPerSec =
      float(res.totalCompletionTokens) / (res.totalEvalDurationMs / 1000.0)

proc makePreview(s: string, maxChars: int = 180): string =
  let single = s.replace("\r", "").replace("\n", " | ").strip()
  if single.len <= maxChars: single
  else: single[0 ..< maxChars] & "..."

# ------------------------------------------------------------------------------
# Mode 1: Standard Iterative ReAct Tool-Calling Loop
# ------------------------------------------------------------------------------
proc runReActAgent*(
  cfg: HarnessConfig,
  reg: ToolRegistry,
  userPrompt: string,
  systemPrompt: string = DefaultSystemPrompt
): AgentRunResult =
  validateHarnessConfig(cfg)
  let tStart = getMonoTime()

  result = AgentRunResult(
    strategy: asReAct,
    model: cfg.modelName,
    ollamaHost: cfg.ollamaHost,
    succeeded: false
  )

  var messages: seq[ChatMessage] = @[
    ChatMessage(role: crSystem, content: systemPrompt),
    ChatMessage(role: crUser, content: userPrompt)
  ]
  let tools = reg.toolDefinitions()

  try:
    for turn in 1 .. cfg.maxAgentTurns:
      result.turnsUsed = turn
      inc result.nodesExpanded

      let resp = chatCompletion(cfg, messages, tools)
      accumulateMetrics(result, resp.metrics)
      messages.add(resp.message)

      # If no tool calls were requested, the assistant has produced its final reply
      if resp.message.toolCalls.len == 0:
        result.finalAnswer = resp.message.content.strip()
        result.succeeded = result.finalAnswer.len > 0
        break

      # Execute every requested tool call sequentially and append `crTool` messages
      for tc in resp.message.toolCalls:
        let execRes = reg.dispatchToolCall(tc)
        result.toolTraces.add(ToolCallTrace(
          turnIndex: turn,
          branchId: "main",
          toolName: tc.name,
          argumentsJson: $tc.arguments,
          ok: execRes.ok,
          durationMs: execRes.durationMs,
          outputPreview: makePreview(execRes.output)
        ))
        messages.add(ChatMessage(
          role: crTool,
          toolName: tc.name,
          toolCallId: tc.id,
          content: execRes.output
        ))

    # Graceful synthesis turn if the model spent all turns calling tools
    if not result.succeeded and result.errorMessage.len == 0:
      messages.add(ChatMessage(
        role: crUser,
        content: "Tool budget reached. Synthesize your final exact answer now based strictly on the tool outputs above."
      ))
      let synthResp = chatCompletion(cfg, messages, tools = @[])
      accumulateMetrics(result, synthResp.metrics)
      messages.add(synthResp.message)
      result.finalAnswer = synthResp.message.content.strip()
      result.succeeded = result.finalAnswer.len > 0

  except CatchableError as exc:
    result.errorMessage = $exc.name & ": " & exc.msg
    result.succeeded = false

  result.transcript = messages
  finalizeThroughput(result, tStart)

# ------------------------------------------------------------------------------
# Helper for Mode 2: Replay Prior Python Snippets in a Trajectory Branch
#   Ensures that when Best-First Tree Search switches between sibling branches,
#   `python_repl` globals match that exact branch's causal history!
# ------------------------------------------------------------------------------
proc syncPythonStateForBranch(reg: ToolRegistry, history: openArray[ChatMessage]) =
  if "python_repl" notin reg.enabledTools:
    return
  reg.resetStatefulTools()
  for msg in history:
    if msg.role == crAssistant:
      for tc in msg.toolCalls:
        if tc.name == "python_repl":
          discard reg.dispatchToolCall(tc)

# ------------------------------------------------------------------------------
# Helper for Mode 2: Score a Candidate Trajectory Node Using `gemma4:e4b`
# ------------------------------------------------------------------------------
proc evaluateBranchNode(
  cfg: HarnessConfig,
  userTask: string,
  branchMessages: openArray[ChatMessage],
  runRes: var AgentRunResult
): tuple[score: float, rationale: string] =
  var summaryLines: seq[string] = @[]
  # Summarize recent steps from the branch trajectory (skip system & initial user)
  let startIdx = min(2, branchMessages.len)
  for i in startIdx ..< branchMessages.len:
    let m = branchMessages[i]
    case m.role
    of crAssistant:
      if m.toolCalls.len > 0:
        for tc in m.toolCalls:
          summaryLines.add("Assistant called " & tc.name & "(" & $tc.arguments & ")")
      if m.content.strip().len > 0:
        summaryLines.add("Assistant answer: " & makePreview(m.content, 300))
    of crTool:
      summaryLines.add("Tool[" & m.toolName & "] -> " & makePreview(m.content, 300))
    else:
      discard

  let evalPrompt =
    "Evaluate how accurately and completely this candidate agent trajectory is progressing toward solving the task.\n" &
    "TASK:\n" & userTask & "\n\n" &
    "TRAJECTORY SO FAR:\n" & summaryLines.join("\n") & "\n\n" &
    "Respond ONLY with a single JSON object of the form: {\"score\": <number 0 to 10>, \"rationale\": \"<brief reason>\"}\n" &
    "Give >= 8.5 ONLY if calculations/facts were verified with tools and the answer is complete and exact."

  let evalMsgs = @[
    ChatMessage(role: crSystem, content: "You are a strict JSON trajectory evaluator. Output valid JSON only."),
    ChatMessage(role: crUser, content: evalPrompt)
  ]

  try:
    let resp = chatCompletion(cfg, evalMsgs, tools = @[], temperatureOverride = 0.0)
    accumulateMetrics(runRes, resp.metrics)
    var raw = resp.message.content.strip()
    # Strip optional markdown code fences around JSON
    let firstBrace = raw.find('{')
    let lastBrace  = raw.rfind('}')
    if firstBrace >= 0 and lastBrace > firstBrace:
      raw = raw[firstBrace .. lastBrace]
    let parsed = parseJson(raw)
    let sc = clamp(parsed{"score"}.getFloat(5.0), 0.0, 10.0)
    let rat = parsed{"rationale"}.getStr("scored")
    return (score: sc, rationale: rat)
  except CatchableError:
    return (score: 5.0, rationale: "fallback heuristic score")

# ------------------------------------------------------------------------------
# Mode 2: Best-First Agentic Tree-Search Planner (`runTreeSearchAgent`)
# ------------------------------------------------------------------------------
proc runTreeSearchAgent*(
  cfg: HarnessConfig,
  reg: ToolRegistry,
  userPrompt: string,
  systemPrompt: string = DefaultSystemPrompt
): AgentRunResult =
  validateHarnessConfig(cfg)
  let tStart = getMonoTime()

  result = AgentRunResult(
    strategy: asTreeSearch,
    model: cfg.modelName,
    ollamaHost: cfg.ollamaHost,
    succeeded: false
  )

  let rootMessages = @[
    ChatMessage(role: crSystem, content: systemPrompt),
    ChatMessage(role: crUser, content: userPrompt)
  ]
  let tools = reg.toolDefinitions()

  var frontier: seq[TreeSearchNode] = @[
    TreeSearchNode(
      nodeId: "root",
      parentId: "",
      depth: 0,
      messages: rootMessages,
      heuristicScore: 5.0,
      rationale: "Initial task state",
      terminal: false,
      finalAnswer: ""
    )
  ]

  var bestTerminal: TreeSearchNode
  var hasTerminal = false
  var bestOverall = frontier[0]
  var nextNodeSeq = 0

  try:
    let maxExpansions = max(2, cfg.treeMaxDepth * cfg.treeBranchFactor)
    var expansionsDone = 0

    while frontier.len > 0 and expansionsDone < maxExpansions:
      # Sort open frontier descending by heuristicScore (Best-First Selection)
      frontier.sort(proc(a, b: TreeSearchNode): int = cmp(b.heuristicScore, a.heuristicScore))
      let current = frontier[0]
      frontier.delete(0)

      if current.depth >= cfg.treeMaxDepth:
        continue

      inc expansionsDone
      result.turnsUsed = expansionsDone

      for bIdx in 0 ..< cfg.treeBranchFactor:
        inc nextNodeSeq
        inc result.nodesExpanded
        let childId = "n" & $nextNodeSeq & "_d" & $(current.depth + 1) & "_b" & $bIdx

        # Candidate 0 uses deterministic temp (0.1); sibling branches explore (0.35+)
        let branchTemp =
          if bIdx == 0: cfg.temperature
          else: min(0.7, cfg.temperature + 0.25 * float(bIdx))

        syncPythonStateForBranch(reg, current.messages)

        var childMsgs = current.messages
        let resp = chatCompletion(cfg, childMsgs, tools, temperatureOverride = branchTemp)
        accumulateMetrics(result, resp.metrics)
        childMsgs.add(resp.message)

        var isTerm = false
        var termAns = ""

        if resp.message.toolCalls.len == 0:
          isTerm = true
          termAns = resp.message.content.strip()
        else:
          for tc in resp.message.toolCalls:
            let execRes = reg.dispatchToolCall(tc)
            result.toolTraces.add(ToolCallTrace(
              turnIndex: current.depth + 1,
              branchId: childId,
              toolName: tc.name,
              argumentsJson: $tc.arguments,
              ok: execRes.ok,
              durationMs: execRes.durationMs,
              outputPreview: makePreview(execRes.output)
            ))
            childMsgs.add(ChatMessage(
              role: crTool,
              toolName: tc.name,
              toolCallId: tc.id,
              content: execRes.output
            ))

        let (score, rationale) = evaluateBranchNode(cfg, userPrompt, childMsgs, result)
        let childNode = TreeSearchNode(
          nodeId: childId,
          parentId: current.nodeId,
          depth: current.depth + 1,
          messages: childMsgs,
          heuristicScore: score,
          rationale: rationale,
          terminal: isTerm,
          finalAnswer: termAns
        )

        if childNode.heuristicScore >= bestOverall.heuristicScore:
          bestOverall = childNode

        if isTerm and termAns.len > 0:
          if (not hasTerminal) or (childNode.heuristicScore > bestTerminal.heuristicScore):
            bestTerminal = childNode
            hasTerminal = true
          # Early exit if `gemma4:e4b` verifier confirms a high-confidence solution
          if childNode.heuristicScore >= 8.5 and current.depth >= 1:
            result.finalAnswer = childNode.finalAnswer
            result.transcript = childNode.messages
            result.succeeded = true
            finalizeThroughput(result, tStart)
            return
        else:
          frontier.add(childNode)

    if hasTerminal:
      result.finalAnswer = bestTerminal.finalAnswer
      result.transcript = bestTerminal.messages
      result.succeeded = true
    else:
      # Synthesize final answer from the highest-value explored trajectory
      var finalMsgs = bestOverall.messages
      finalMsgs.add(ChatMessage(
        role: crUser,
        content: "Provide the exact final answer now using the verified tool observations above."
      ))
      let synth = chatCompletion(cfg, finalMsgs, tools = @[], temperatureOverride = 0.0)
      accumulateMetrics(result, synth.metrics)
      finalMsgs.add(synth.message)
      result.finalAnswer = synth.message.content.strip()
      result.transcript = finalMsgs
      result.succeeded = result.finalAnswer.len > 0

  except CatchableError as exc:
    result.errorMessage = $exc.name & ": " & exc.msg
    result.succeeded = false

  finalizeThroughput(result, tStart)
