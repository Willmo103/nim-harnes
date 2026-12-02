# ==============================================================================
# src/harness/tools/tree_search.nim
# ==============================================================================
# Live Coding Tool #4: Bounded-Depth Structural Directory & Symbol Tree Search
# (`tree_search`).
#
# PURPOSE:
#   Gives `gemma4:e4b` rapid structural awareness over deep multi-package
#   repositories WITHOUT dumping entire files into context:
#     1. Renders a pruned, bounded-depth ASCII directory tree inside the
#        whitelisted `allowedReadRoots` sandbox (enforcing the exact same
#        `resolveWhitelistedPath` containment guarantees as `readonly_dir_search`).
#     2. Extracts top-level structural code symbols (`proc`, `func`, `type`,
#        `def`, `class`, `async def`, `const`, Markdown `#` headers) from source
#        files so the LLM sees module outlines right inside the tree!
#     3. When an optional `query` keyword is provided, performs **Best-First
#        Structural Tree Ranking**: scores every file/directory node by filename
#        match + symbol match + path relevance and returns both the pruned tree
#        AND the top-ranked structural hits with exact line numbers!
# ==============================================================================

import std/[os, json, strutils, monotimes, times, algorithm]
import ../[config, types]
import ./readonly_search

type
  RankedSymbolHit = object
    filePath: string
    score: int
    matchedSymbols: seq[string]

# ------------------------------------------------------------------------------
# Lightweight Multi-Language Structural Symbol Extractor
#   Supports Nim, Python, JS/TS, Go, Rust, and Markdown headings without external
#   C tree-sitter bindings so container builds remain 100% pure Nim.
# ------------------------------------------------------------------------------
proc extractTopSymbols(filePath: string, maxSymbols: int = 8): seq[string] =
  let ext = splitFile(filePath).ext.toLowerAscii()
  const supportedExts = [
    ".nim", ".py", ".js", ".ts", ".go", ".rs", ".md", ".json", ".toml", ".yaml", ".yml"
  ]
  if ext notin supportedExts:
    return @[]

  var raw = ""
  try:
    if getFileSize(filePath) > 512_000:
      return @[]
    raw = readFile(filePath)
  except CatchableError:
    return @[]

  let fileLines = raw.splitLines()
  for lno, line in fileLines:
    let trimmed = line.strip()
    if trimmed.len == 0 or trimmed.startsWith("#!") or trimmed.startsWith("//"):
      continue

    var isSymbol = false
    case ext
    of ".nim":
      if trimmed.startsWith("proc ") or trimmed.startsWith("func ") or
         trimmed.startsWith("iterator ") or trimmed.startsWith("template ") or
         (line.len > 2 and line.startsWith("  ") and trimmed.endsWith("* = object")):
        isSymbol = true
    of ".py":
      let lhs = if "=" in trimmed: trimmed.split('=')[0].strip() else: ""
      if trimmed.startsWith("def ") or trimmed.startsWith("async def ") or
         trimmed.startsWith("class ") or
         (not line.startsWith(" ") and lhs.len > 1 and lhs == lhs.toUpperAscii() and lhs != lhs.toLowerAscii()):
        isSymbol = true
    of ".js", ".ts":
      if trimmed.startsWith("function ") or trimmed.startsWith("export function ") or
         trimmed.startsWith("export const ") or trimmed.startsWith("class "):
        isSymbol = true
    of ".go":
      if trimmed.startsWith("func ") or trimmed.startsWith("type "):
        isSymbol = true
    of ".rs":
      if trimmed.startsWith("pub fn ") or trimmed.startsWith("fn ") or
         trimmed.startsWith("pub struct ") or trimmed.startsWith("struct "):
        isSymbol = true
    of ".md":
      if trimmed.startsWith("# ") or trimmed.startsWith("## ") or trimmed.startsWith("### "):
        isSymbol = true
    else:
      discard

    if isSymbol:
      let cleanSig =
        if trimmed.len > 72: trimmed[0 ..< 72] & "..."
        else: trimmed
      result.add("L" & $(lno + 1) & ":" & cleanSig)
      if result.len >= maxSymbols:
        break

# ------------------------------------------------------------------------------
# Recursive Bounded-Depth ASCII Tree Builder + Symbol Scorer
# ------------------------------------------------------------------------------
proc walkTreeNode(
  cfg: HarnessConfig,
  dirPath: string,
  prefix: string,
  depth: int,
  maxDepth: int,
  includeSymbols: bool,
  queryLower: string,
  renderedLines: var seq[string],
  rankedHits: var seq[RankedSymbolHit],
  entryCounter: var int
) =
  if depth > maxDepth or entryCounter >= cfg.maxTreeEntries:
    return

  var children: seq[tuple[isDir: bool, name: string, fullPath: string]] = @[]
  for kind, childPath in walkDir(dirPath, checkDir = false):
    let name = extractFilename(childPath)
    if kind == pcDir:
      if name in IgnoredDirNames:
        continue
      try:
        let safeDir = resolveWhitelistedPath(cfg, childPath)
        children.add((isDir: true, name: name, fullPath: safeDir))
      except SandboxAccessError:
        discard
    elif kind == pcFile:
      try:
        let safeFile = resolveWhitelistedPath(cfg, childPath)
        children.add((isDir: false, name: name, fullPath: safeFile))
      except SandboxAccessError:
        discard

  # Sort directories first, then alphabetical by name for deterministic output
  children.sort(proc(a, b: tuple[isDir: bool, name: string, fullPath: string]): int =
    if a.isDir != b.isDir:
      return (if a.isDir: -1 else: 1)
    return cmp(a.name, b.name)
  )

  for idx, item in children:
    if entryCounter >= cfg.maxTreeEntries:
      renderedLines.add(prefix & "... (tree capped at maxTreeEntries=" & $cfg.maxTreeEntries & ")")
      return

    let isLast = (idx == children.high)
    let connector = if isLast: "`-- " else: "|-- "
    let childPrefix = prefix & (if isLast: "    " else: "|   ")

    if item.isDir:
      inc entryCounter
      renderedLines.add(prefix & connector & item.name & "/")
      walkTreeNode(
        cfg, item.fullPath, childPrefix, depth + 1, maxDepth,
        includeSymbols, queryLower, renderedLines, rankedHits, entryCounter
      )
    else:
      inc entryCounter
      let fSize = try: getFileSize(item.fullPath) except CatchableError: 0'i64
      let symbols =
        if includeSymbols or queryLower.len > 0: extractTopSymbols(item.fullPath, 10)
        else: @[]

      var lineDesc = prefix & connector & item.name & " (" & $fSize & " B)"
      if includeSymbols and symbols.len > 0:
        let previewCount = min(3, symbols.len)
        lineDesc.add("  [" & symbols[0 ..< previewCount].join(" | ") & "]")
      renderedLines.add(lineDesc)

      # Score against `query` if provided
      if queryLower.len > 0:
        var score = 0
        var matchedSyms: seq[string] = @[]
        if item.name.toLowerAscii().contains(queryLower):
          score += 50
        if item.fullPath.toLowerAscii().contains(queryLower):
          score += 20
        for sym in symbols:
          if sym.toLowerAscii().contains(queryLower):
            score += 35
            matchedSyms.add(sym)

        # Also check content keyword presence if lightweight text file
        if fSize <= cfg.maxFileScanBytes:
          try:
            let bodyLower = readFile(item.fullPath).toLowerAscii()
            if bodyLower.contains(queryLower):
              score += 15
          except CatchableError:
            discard

        if score > 0:
          rankedHits.add(RankedSymbolHit(
            filePath: item.fullPath.replace('\\', '/'),
            score: score,
            matchedSymbols: matchedSyms
          ))

# ------------------------------------------------------------------------------
# Tool Execution Entry Point
# ------------------------------------------------------------------------------
proc executeTreeSearch*(
  cfg: HarnessConfig,
  args: JsonNode,
  callId: string = ""
): ToolExecutionResult =
  let t0 = getMonoTime()
  let reqPath        = args{"path"}.getStr("").strip()
  let query          = args{"query"}.getStr("").strip()
  let requestedDepth = args{"max_depth"}.getInt(cfg.maxTreeDepth)
  let effectiveDepth = clamp(requestedDepth, 1, cfg.maxTreeDepth + 3)
  let includeSymbols = args{"include_symbols"}.getBool(true)

  try:
    var rootsToWalk: seq[string] = @[]
    if reqPath.len == 0:
      for r in cfg.allowedReadRoots:
        if dirExists(r):
          rootsToWalk.add(r)
    else:
      let safeRoot = resolveWhitelistedPath(cfg, reqPath)
      if not dirExists(safeRoot):
        raise newException(IOError, "Directory does not exist: " & safeRoot)
      rootsToWalk.add(safeRoot)

    var renderedLines: seq[string] = @[]
    var rankedHits: seq[RankedSymbolHit] = @[]
    var entryCounter = 0
    let queryLower = query.toLowerAscii()

    for rootDir in rootsToWalk:
      renderedLines.add("ROOT: " & rootDir.replace('\\', '/') & "/")
      walkTreeNode(
        cfg = cfg,
        dirPath = rootDir,
        prefix = "",
        depth = 1,
        maxDepth = effectiveDepth,
        includeSymbols = includeSymbols,
        queryLower = queryLower,
        renderedLines = renderedLines,
        rankedHits = rankedHits,
        entryCounter = entryCounter
      )

    var outputSections: seq[string] = @[]
    if queryLower.len > 0:
      rankedHits.sort(proc(a, b: RankedSymbolHit): int = cmp(b.score, a.score))
      outputSections.add("BEST_FIRST_TREE_MATCHES for '" & query & "' (" & $rankedHits.len & " candidate files):")
      let topK = min(15, rankedHits.len)
      if topK == 0:
        outputSections.add("  (no structural matches found; full bounded tree shown below)")
      else:
        for i in 0 ..< topK:
          let h = rankedHits[i]
          let symPart =
            if h.matchedSymbols.len > 0: " -> symbols: " & h.matchedSymbols.join(", ")
            else: ""
          outputSections.add("  [" & $(i + 1) & "] score=" & $h.score & " " & h.filePath & symPart)
      outputSections.add("")

    outputSections.add("DIRECTORY_TREE (max_depth=" & $effectiveDepth & ", entries=" & $entryCounter & "):")
    outputSections.add(renderedLines.join("\n"))

    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "tree_search",
      callId: callId,
      ok: true,
      output: truncateOutput(outputSections.join("\n"), cfg.maxToolOutputBytes),
      durationMs: dur
    )
  except CatchableError as exc:
    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "tree_search",
      callId: callId,
      ok: false,
      output: $exc.name & ": " & exc.msg,
      durationMs: dur
    )

# ------------------------------------------------------------------------------
# Tool Schema Definition Advertised to `gemma4:e4b`
# ------------------------------------------------------------------------------
proc treeSearchToolDef*(cfg: HarnessConfig): ToolDefinition =
  ToolDefinition(
    name: "tree_search",
    description:
      "Explore directory hierarchy and structural source-code symbols (functions, " &
      "classes, types, headings) inside whitelisted directories up to `max_depth`. " &
      "Pass an optional `query` keyword to rank candidate files and symbols via " &
      "best-first structural scoring.",
    parametersSchema: %*{
      "type": "object",
      "properties": {
        "path": {
          "type": "string",
          "description": "Optional subdirectory within whitelisted roots to inspect (omit to inspect all whitelisted roots)."
        },
        "query": {
          "type": "string",
          "description": "Optional symbol, filename, or concept keyword used to score and rank candidate files."
        },
        "max_depth": {
          "type": "integer",
          "description": "Maximum folder recursion depth (default " & $cfg.maxTreeDepth & ")."
        },
        "include_symbols": {
          "type": "boolean",
          "description": "Include top-level function/class/proc declarations next to each file (default true)."
        }
      }
    }
  )
