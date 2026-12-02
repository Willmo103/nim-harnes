# ==============================================================================
# tests/test_harness.nim
# ==============================================================================
# Deterministic Unit, Invariant, and Security Sandbox Tests for `nim_harnes`.
#
# Run locally or inside Docker via:
#   nim c -r --threads:on --path:src tests/test_harness.nim
# ==============================================================================

import std/[unittest, os, json, strutils]
import harness/[config, types, ollama_client]
import harness/tools/[readonly_search, tree_search, python_repl]

suite "Harness Invariants & Hard-Coded Locks":
  test "Default config locks Ollama host to http://192.168.0.116:11434 and model to gemma4:e4b":
    let cfg = newDefaultHarnessConfig()
    check cfg.ollamaHost == "http://192.168.0.116:11434"
    check cfg.modelName == "gemma4:e4b"
    validateHarnessConfig(cfg, requireTools = false)

  test "Mutating ollamaHost or modelName raises HarnessConfigError loudly":
    var badHostCfg = newDefaultHarnessConfig()
    badHostCfg.ollamaHost = "http://localhost:11434"
    expect(HarnessConfigError):
      validateHarnessConfig(badHostCfg)

    var badModelCfg = newDefaultHarnessConfig()
    badModelCfg.modelName = "gemma4:e2b"
    expect(HarnessConfigError):
      validateHarnessConfig(badModelCfg)

suite "Readonly Directory Search & Canonical Path Sandbox":
  test "Allows whitelisted files and blocks traversal & prefix-collision escapes":
    let tmpBase = getTempDir() / "nim_harnes_unit_sandbox"
    if dirExists(tmpBase): removeDir(tmpBase)
    let safeDir = tmpBase / "repo"
    let evilSibling = tmpBase / "repo_secret"
    createDir(safeDir / "sub")
    createDir(evilSibling)
    defer: removeDir(tmpBase)

    writeFile(safeDir / "sub" / "app.py", "MAGIC_PORT = 9091\ndef start_server():\n    return MAGIC_PORT\n")
    writeFile(evilSibling / "keys.txt", "FORBIDDEN_KEY=12345\n")

    let cfg = newDefaultHarnessConfig(allowedRoots = @[safeDir])

    # Whitelisted grep succeeds
    let grepRes = executeReadonlySearch(cfg, %*{
      "action": "grep",
      "query": "MAGIC_PORT"
    })
    check grepRes.ok
    check grepRes.output.contains("9091")

    # Bare filename `read_file` resolves uniquely inside whitelisted subdir
    let subReadRes = executeReadonlySearch(cfg, %*{
      "action": "read_file",
      "path": "app.py"
    })
    check subReadRes.ok
    check subReadRes.output.contains("def start_server")

    # Parent traversal (`..`) is blocked
    expect(SandboxAccessError):
      discard resolveWhitelistedPath(cfg, safeDir / ".." / "repo_secret" / "keys.txt")

    # Prefix-collision (`repo` vs `repo_secret`) is blocked
    let escapeRes = executeReadonlySearch(cfg, %*{
      "action": "read_file",
      "path": evilSibling / "keys.txt"
    })
    check (not escapeRes.ok)
    check escapeRes.output.contains("ACCESS_DENIED")

  test "Structural tree_search extracts symbols and ranks query matches":
    let tmpBase = getTempDir() / "nim_harnes_unit_tree"
    if dirExists(tmpBase): removeDir(tmpBase)
    createDir(tmpBase / "pkg" / "engine")
    defer: removeDir(tmpBase)

    writeFile(tmpBase / "pkg" / "engine" / "router.nim",
      "proc computeRouteWeight*(hops: int): int =\n  result = hops * 7\n")

    let cfg = newDefaultHarnessConfig(allowedRoots = @[tmpBase])
    let treeRes = executeTreeSearch(cfg, %*{
      "query": "computeRouteWeight",
      "max_depth": 4
    })
    check treeRes.ok
    check treeRes.output.contains("BEST_FIRST_TREE_MATCHES")
    check treeRes.output.contains("router.nim")

suite "Ollama Protocol Serialization & Stateful Python REPL":
  test "Serializes assistant tool_calls and tool responses accurately":
    let msgs = @[
      ChatMessage(role: crUser, content: "Compute 2+2"),
      ChatMessage(
        role: crAssistant,
        content: "",
        toolCalls: @[ToolCallRequest(id: "call_1", name: "python_repl", arguments: %*{"code": "2+2"})]
      ),
      ChatMessage(role: crTool, toolName: "python_repl", toolCallId: "call_1", content: "RESULT:\n4")
    ]
    let js = serializeMessages(msgs)
    check js.len == 3
    check js[1]["tool_calls"][0]["function"]["name"].getStr() == "python_repl"
    check js[2]["role"].getStr() == "tool"
    check js[2]["tool_name"].getStr() == "python_repl"
    check js[2]["tool_call_id"].getStr() == "call_1"

  test "Parses Ollama /api/chat tool_calls JArray response without JObject pairs() trap":
    let samplePayload = """{
      "model": "gemma4:e4b",
      "message": {
        "role": "assistant",
        "content": "",
        "tool_calls": [
          {
            "id": "call_abc123",
            "function": {
              "index": 0,
              "name": "python_repl",
              "arguments": {"code": "print(42)"}
            }
          }
        ]
      },
      "done": true,
      "done_reason": "stop",
      "total_duration": 800000000,
      "prompt_eval_count": 50,
      "eval_count": 20,
      "eval_duration": 400000000
    }"""
    let parsed = parseChatResponseJson(samplePayload, "gemma4:e4b", 810.0)
    check parsed.model == "gemma4:e4b"
    check parsed.message.toolCalls.len == 1
    check parsed.message.toolCalls[0].id == "call_abc123"
    check parsed.message.toolCalls[0].name == "python_repl"
    check parsed.message.toolCalls[0].arguments["code"].getStr() == "print(42)"
    check parsed.metrics.evalCount == 20

  test "Persistent Python REPL retains state, recovers from exceptions, and resets":
    let cfg = newDefaultHarnessConfig()
    if cfg.pythonBin.len > 0:
      let sess = newPythonReplSession(cfg)
      defer: sess.close()

      let r1 = sess.executePython("x_val = 144\nimport math\nint(math.isqrt(x_val))")
      check r1.ok
      check r1.output.contains("12")

      # Exception does not crash persistent REPL worker
      let rErr = sess.executePython("1 / 0")
      check (not rErr.ok)
      check rErr.output.contains("ZeroDivisionError")

      # Prior state `x_val` is still intact after ZeroDivisionError!
      let r2 = sess.executePython("x_val + 6")
      check r2.ok
      check r2.output.contains("150")

      # Reset clears `x_val`
      let rReset = sess.executePython("x_val", resetFirst = true)
      check (not rReset.ok)
      check rReset.output.contains("NameError")
