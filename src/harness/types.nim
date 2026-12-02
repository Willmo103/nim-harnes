# ==============================================================================
# src/harness/types.nim
# ==============================================================================
# Core Domain & Telemetry Data Structures for `nim_harnes`.
#
# DESIGN NOTES (Rule DEV_01 — Modular Vertical-Slice Architecture):
#   - Cross-cutting types shared across the Ollama HTTP client, live coding tool
#     executors, ReAct agent loop, Best-First Tree-Search planner, and benchmark
#     suite live exclusively here and in `config.nim` to guarantee zero circular
#     imports across sibling modules.
#   - Every field of LLM and tool telemetry is strongly typed so benchmark runs
#     capture exact nanosecond timings, token counts, tool round-trips, and
#     ground-truth verification verdicts without ad-hoc JSON manipulation.
# ==============================================================================

import std/[json]

type
  # ----------------------------------------------------------------------------
  # Chat & Tool Calling Protocol Types (Aligned to Ollama `/api/chat` v0.6+)
  # ----------------------------------------------------------------------------
  ChatRole* = enum
    ## Standard conversation roles understood by Ollama's Gemma 4 renderer.
    crSystem    = "system"
    crUser      = "user"
    crAssistant = "assistant"
    crTool      = "tool"

  ToolCallRequest* = object
    ## Represents a single structured function/tool invocation emitted by
    ## `gemma4:e4b` inside `message.tool_calls[]`.
    id*: string            ## Unique call identifier (e.g., `call_wf8zmni0`)
    name*: string          ## Registered tool name (e.g., `python_repl`)
    arguments*: JsonNode   ## Parsed JSON object of arguments matching tool schema

  ChatMessage* = object
    ## Single message turn stored in the conversation trajectory.
    ## When `role == crAssistant` and the model invokes tools, `toolCalls` is
    ## populated. When `role == crTool`, `toolName` and `toolCallId` link the
    ## execution output back to the originating `ToolCallRequest`.
    role*: ChatRole
    content*: string
    thinking*: string              ## Optional reasoning trace if `think=true`
    toolCalls*: seq[ToolCallRequest]
    toolName*: string              ## Required when `role == crTool`
    toolCallId*: string            ## Correlates tool output to `ToolCallRequest.id`

  ToolDefinition* = object
    ## JSON-Schema metadata advertised to `gemma4:e4b` in `/api/chat` `tools[]`.
    name*: string
    description*: string
    parametersSchema*: JsonNode    ## Valid JSON Schema (`{"type": "object", ...}`)

  ToolExecutionResult* = object
    ## Structured outcome returned by any live coding tool (`python_repl`,
    ## `chrome_browser`, `readonly_dir_search`, `tree_search`).
    toolName*: string
    callId*: string
    ok*: bool                      ## `true` if tool completed without error/block
    output*: string                ## Bounded UTF-8 text returned to the LLM
    durationMs*: float             ## Wall-clock execution time of the tool in ms

  # ----------------------------------------------------------------------------
  # Ollama Inference & Telemetry Types
  # ----------------------------------------------------------------------------
  OllamaTurnMetrics* = object
    ## Fine-grained timing & token metrics reported directly by Ollama's
    ## `llamacpp` / `ggml` runner on every `/api/chat` response, converted from
    ## nanoseconds to milliseconds alongside wall-clock HTTP round-trip time.
    httpWallMs*: float             ## End-to-end HTTP client latency (ms)
    totalDurationMs*: float        ## Ollama server `total_duration` (ns -> ms)
    loadDurationMs*: float         ## Model VRAM load overhead `load_duration` (ms)
    promptEvalCount*: int          ## Input context tokens evaluated
    promptEvalDurationMs*: float   ## Prompt prefill time (ms)
    evalCount*: int                ## Generated output tokens
    evalDurationMs*: float         ## Token generation time (ms)
    tokensPerSec*: float           ## `evalCount / (evalDurationMs / 1000.0)`

  OllamaChatResponse* = object
    ## Parsed response envelope from `POST http://192.168.0.116:11434/api/chat`.
    model*: string
    message*: ChatMessage
    done*: bool
    doneReason*: string
    metrics*: OllamaTurnMetrics

  # ----------------------------------------------------------------------------
  # Agent Execution & Tree-Search Reasoning Types
  # ----------------------------------------------------------------------------
  AgentStrategy* = enum
    ## Reasoning loop strategy used to solve a task:
    ## - `asReAct`: Standard iterative Reason + Act tool-calling loop.
    ## - `asTreeSearch`: Best-First / Tree-of-Thoughts multi-branch expansion
    ##   where `gemma4:e4b` proposes candidate action branches, executes tools
    ##   in isolated snapshots, scores partial trajectories, and expands the
    ##   highest-value branch.
    asReAct      = "react_loop"
    asTreeSearch = "best_first_tree_search"

  ToolCallTrace* = object
    ## Audit log entry for one tool call executed during an agent run.
    turnIndex*: int
    branchId*: string
    toolName*: string
    argumentsJson*: string
    ok*: bool
    durationMs*: float
    outputPreview*: string

  TreeSearchNode* = object
    ## Single state node inside the Best-First Agentic Tree-Search planner.
    nodeId*: string
    parentId*: string
    depth*: int
    messages*: seq[ChatMessage]
    heuristicScore*: float         ## Score in `[0.0, 10.0]` assigned by evaluator
    rationale*: string             ## Short explanation from evaluator step
    terminal*: bool                ## True when assistant produced a final answer
    finalAnswer*: string

  AgentRunResult* = object
    ## Complete execution record returned by `runReActAgent` or
    ## `runTreeSearchAgent`, powering CLI output and benchmark reports.
    strategy*: AgentStrategy
    model*: string
    ollamaHost*: string
    succeeded*: bool               ## Agent reached a final non-empty answer
    finalAnswer*: string
    turnsUsed*: int
    nodesExpanded*: int            ## `1` per turn in ReAct; total nodes in TreeSearch
    totalWallMs*: float
    totalPromptTokens*: int
    totalCompletionTokens*: int
    totalEvalDurationMs*: float
    avgTokensPerSec*: float
    toolTraces*: seq[ToolCallTrace]
    transcript*: seq[ChatMessage]
    errorMessage*: string

  # ----------------------------------------------------------------------------
  # Benchmark Suite Types
  # ----------------------------------------------------------------------------
  BenchmarkCaseResult* = object
    ## Ground-truth benchmark evaluation for one live `gemma4:e4b` task.
    taskId*: string
    title*: string
    category*: string
    expectedTools*: seq[string]
    passed*: bool
    verificationNote*: string
    agentResult*: AgentRunResult
