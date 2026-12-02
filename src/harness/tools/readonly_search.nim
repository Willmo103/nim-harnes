# ==============================================================================
# src/harness/tools/readonly_search.nim
# ==============================================================================
# Live Coding Tool #3: Read-Only Whitelisted Directory Search & File Inspector
# (`readonly_dir_search`).
#
# SECURITY & SANDBOX GUARANTEES:
#   1. ZERO WRITE CAPABILITY:
#      Opens files exclusively in `fmRead` mode (`readFile` / `lines`). Contains
#      zero file-creation, mutation, deletion, or shell-execution primitives.
#   2. STRICT WHITELIST CONTAINMENT (`cfg.allowedReadRoots`):
#      Every requested directory or file path is canonicalized (`expandFilename`
#      resolving `..`, `.`, and OS symlinks) and checked against segment-exact
#      prefixes of `cfg.allowedReadRoots`.
#      - Rejects prefix-collision tricks (`/allowed/repo` vs `/allowed/repo_evil`).
#      - Rejects `..` path traversal (`/allowed/repo/../../etc/passwd`).
#      - Rejects symlinks pointing outside `allowedReadRoots`.
#   3. BOUNDED RESOURCE CONSUMPTION:
#      Skips binary files (NUL-byte heuristic) and files larger than
#      `cfg.maxFileScanBytes`, caps grep hits at `cfg.maxSearchMatches`, and caps
#      contiguous line reads at `cfg.maxReadLines`.
# ==============================================================================

import std/[os, json, strutils, monotimes, times, algorithm]
import ../[config, types]

type
  SandboxAccessError* = object of CatchableError
    ## Raised whenever a tool call attempts to read or scan outside
    ## `cfg.allowedReadRoots`.

const IgnoredDirNames* = [
  ".git", ".hg", ".svn", "node_modules", "__pycache__",
  ".runtimes", "nimcache", ".venv", "venv", "dist", "build"
]

# ------------------------------------------------------------------------------
# Path Canonicalization & Segment-Exact Whitelist Verification
# ------------------------------------------------------------------------------
proc normalizeForCompare(p: string): string =
  result = p.replace('\\', '/')
  while result.len > 1 and result.endsWith("/"):
    result.setLen(result.len - 1)
  when defined(windows):
    result = result.toLowerAscii()

proc canonicalizeExistingOrParent(rawPath: string): string =
  ## Resolves symlinks and `..` segments using OS `expandFilename` on the
  ## deepest existing ancestor so neither symlinks nor `..` can bypass checks.
  let absPath = normalizedPath(absolutePath(rawPath))
  if fileExists(absPath) or dirExists(absPath):
    return expandFilename(absPath)

  # Walk up until an existing parent is found, canonicalize it, and re-append tail
  var cur = absPath
  var tailParts: seq[string] = @[]
  while cur.len > 0 and not dirExists(cur) and not fileExists(cur):
    let (parent, name) = splitPath(cur)
    if parent == cur or name.len == 0:
      break
    tailParts.add(name)
    cur = parent

  var base = if dirExists(cur) or fileExists(cur): expandFilename(cur) else: cur
  for i in countdown(tailParts.high, 0):
    base = base / tailParts[i]
  return normalizedPath(base)

proc resolveWhitelistedPath*(cfg: HarnessConfig, requestedPath: string): string =
  ## Resolves `requestedPath` (absolute, or relative to a whitelisted root) and
  ## verifies it resides strictly inside at least one `cfg.allowedReadRoots` entry.
  ## Raises `SandboxAccessError` loudly on any violation.
  if cfg.allowedReadRoots.len == 0:
    raise newException(SandboxAccessError, "No allowedReadRoots configured.")

  let trimmed = requestedPath.strip()
  var candidatePaths: seq[string] = @[]

  if trimmed.len == 0 or trimmed == ".":
    candidatePaths.add(cfg.allowedReadRoots[0])
  elif isAbsolute(trimmed):
    candidatePaths.add(trimmed)
  else:
    # Try resolving relative paths against each whitelisted root first
    for root in cfg.allowedReadRoots:
      candidatePaths.add(root / trimmed)
    candidatePaths.add(trimmed)

  var firstResolved = ""
  for cand in candidatePaths:
    let canonCand = canonicalizeExistingOrParent(cand)
    if firstResolved.len == 0:
      firstResolved = canonCand

    let normCand = normalizeForCompare(canonCand)
    for rawRoot in cfg.allowedReadRoots:
      let canonRoot = canonicalizeExistingOrParent(rawRoot)
      let normRoot = normalizeForCompare(canonRoot)
      let insideRoot =
        (normCand == normRoot) or
        normCand.startsWith(normRoot & "/")

      if insideRoot:
        # Prefer an existing match if multiple relative roots are configured
        if fileExists(canonCand) or dirExists(canonCand):
          return canonCand
        result = canonCand

  if result.len > 0:
    return result

  raise newException(
    SandboxAccessError,
    "ACCESS_DENIED: Path '" & requestedPath & "' (resolved: '" & firstResolved &
    "') is outside whitelisted read-only directories: " & $cfg.allowedReadRoots
  )

# ------------------------------------------------------------------------------
# Helper: Simple Wildcard Glob Matcher (`*` and `?`) for File Filtering
# ------------------------------------------------------------------------------
proc matchesGlob*(filename, pattern: string): bool =
  let pat = pattern.strip()
  if pat.len == 0 or pat == "*":
    return true

  let f = filename.toLowerAscii()
  let p = pat.toLowerAscii()

  var fi = 0
  var pi = 0
  var starIdx = -1
  var matchIdx = 0

  while fi < f.len:
    if pi < p.len and (p[pi] == '?' or p[pi] == f[fi]):
      inc fi
      inc pi
    elif pi < p.len and p[pi] == '*':
      starIdx = pi
      matchIdx = fi
      inc pi
    elif starIdx != -1:
      pi = starIdx + 1
      inc matchIdx
      fi = matchIdx
    else:
      return false

  while pi < p.len and p[pi] == '*':
    inc pi

  return pi == p.len

proc isLikelyBinary(content: string): bool =
  let checkLen = min(content.len, 1024)
  for i in 0 ..< checkLen:
    if content[i] == '\0':
      return true
  return false

# ------------------------------------------------------------------------------
#Recursive Safe File Collector Inside a Whitelisted Directory
# ------------------------------------------------------------------------------
proc collectWhitelistedFiles*(
  cfg: HarnessConfig,
  startDir: string,
  fileGlob: string = "*"
): seq[string] =
  var stack = @[startDir]
  while stack.len > 0:
    let curDir = stack.pop()
    for kind, entryPath in walkDir(curDir, checkDir = false):
      let baseName = extractFilename(entryPath)
      case kind
      of pcDir:
        if baseName notin IgnoredDirNames:
          # Re-verify directory is not a symlink escaping whitelist
          try:
            let verifiedDir = resolveWhitelistedPath(cfg, entryPath)
            stack.add(verifiedDir)
          except SandboxAccessError:
            discard
      of pcFile:
        if matchesGlob(baseName, fileGlob):
          try:
            let verifiedFile = resolveWhitelistedPath(cfg, entryPath)
            if getFileSize(verifiedFile) <= cfg.maxFileScanBytes:
              result.add(verifiedFile)
          except CatchableError:
            discard
      else:
        # Skip `pcLinkToFile` / `pcLinkToDir` unless resolved inside whitelist:
        try:
          let resolvedSym = resolveWhitelistedPath(cfg, entryPath)
          if fileExists(resolvedSym) and matchesGlob(baseName, fileGlob):
            if getFileSize(resolvedSym) <= cfg.maxFileScanBytes:
              result.add(resolvedSym)
        except CatchableError:
          discard
  result.sort()

# ------------------------------------------------------------------------------
# Tool Execution Entry Point (`list_roots`, `grep`, `read_file`)
# ------------------------------------------------------------------------------
proc executeReadonlySearch*(
  cfg: HarnessConfig,
  args: JsonNode,
  callId: string = ""
): ToolExecutionResult =
  let t0 = getMonoTime()
  let action        = args{"action"}.getStr("grep").toLowerAscii().strip()
  let requestedPath = args{"path"}.getStr("").strip()
  let query         = args{"query"}.getStr("")
  let fileGlob      = args{"file_pattern"}.getStr("*")
  let caseSensitive = args{"case_sensitive"}.getBool(false)
  let startLine     = max(1, args{"start_line"}.getInt(1))
  let endLineArg    = args{"end_line"}.getInt(startLine + cfg.maxReadLines - 1)

  try:
    var outLines: seq[string] = @[]

    case action
    of "list_roots":
      outLines.add("WHITELISTED_READONLY_ROOTS (" & $cfg.allowedReadRoots.len & "):")
      for idx, r in cfg.allowedReadRoots:
        outLines.add("  [" & $idx & "] " & r.replace('\\', '/'))

    of "read_file":
      if requestedPath.len == 0:
        raise newException(ValueError, "`action='read_file'` requires a `path` argument.")
      var safeFile = resolveWhitelistedPath(cfg, requestedPath)
      # Ergonomic whitelisted subpath lookup: if the caller passed a bare filename
      # or partial subpath (e.g., `digest_protocol.md` instead of `spec/digest_protocol.md`),
      # resolve uniquely within `allowedReadRoots` without ever leaving the sandbox.
      if (not fileExists(safeFile)) and (not isAbsolute(requestedPath)):
        let normSuffix = "/" & requestedPath.replace('\\', '/').strip(chars = {'/'})
        var matches: seq[string] = @[]
        for root in cfg.allowedReadRoots:
          if dirExists(root):
            for f in collectWhitelistedFiles(cfg, root):
              let normF = f.replace('\\', '/')
              if normF.endsWith(normSuffix) or extractFilename(normF) == extractFilename(requestedPath):
                matches.add(f)
        if matches.len == 1:
          safeFile = resolveWhitelistedPath(cfg, matches[0])
        elif matches.len > 1:
          raise newException(
            IOError,
            "Ambiguous relative path '" & requestedPath & "'; matches multiple whitelisted files: " & $matches
          )

      if not fileExists(safeFile):
        raise newException(IOError, "File does not exist: " & safeFile)
      if getFileSize(safeFile) > cfg.maxFileScanBytes:
        raise newException(IOError, "File exceeds maxFileScanBytes (" & $cfg.maxFileScanBytes & ").")

      let raw = readFile(safeFile)
      if isLikelyBinary(raw):
        raise newException(IOError, "Refusing to read binary file: " & safeFile)

      let allLines = raw.splitLines()
      let cappedEnd = min(allLines.len, min(endLineArg, startLine + cfg.maxReadLines - 1))
      outLines.add("FILE: " & safeFile.replace('\\', '/') &
                   " (showing lines " & $startLine & ".." & $cappedEnd &
                   " of " & $allLines.len & ")")
      if startLine <= allLines.len:
        for lineIdx in (startLine - 1) ..< cappedEnd:
          outLines.add($(lineIdx + 1) & ": " & allLines[lineIdx])

    of "grep":
      if query.len == 0:
        raise newException(ValueError, "`action='grep'` requires a non-empty `query` string.")

      var targetFiles: seq[string] = @[]
      if requestedPath.len == 0:
        # Search across ALL whitelisted roots when `path` is omitted!
        for root in cfg.allowedReadRoots:
          if dirExists(root):
            targetFiles.add(collectWhitelistedFiles(cfg, root, fileGlob))
          elif fileExists(root):
            targetFiles.add(root)
      else:
        let safeTarget = resolveWhitelistedPath(cfg, requestedPath)
        if fileExists(safeTarget):
          targetFiles.add(safeTarget)
        elif dirExists(safeTarget):
          targetFiles.add(collectWhitelistedFiles(cfg, safeTarget, fileGlob))
        else:
          raise newException(IOError, "Search path does not exist: " & safeTarget)

      let needle = if caseSensitive: query else: query.toLowerAscii()
      var hitCount = 0

      for fpath in targetFiles:
        if hitCount >= cfg.maxSearchMatches:
          break
        let raw = readFile(fpath)
        if isLikelyBinary(raw):
          continue
        let fLines = raw.splitLines()
        for lno, lineText in fLines:
          let hay = if caseSensitive: lineText else: lineText.toLowerAscii()
          if hay.contains(needle):
            inc hitCount
            outLines.add(fpath.replace('\\', '/') & ":" & $(lno + 1) & ": " & lineText.strip())
            if hitCount >= cfg.maxSearchMatches:
              break

      if hitCount == 0:
        outLines.add("NO_MATCHES for query '" & query & "' (scanned " & $targetFiles.len & " files).")
      else:
        outLines.insert(
          "GREP_MATCHES (" & $hitCount & " hits across " & $targetFiles.len & " scanned files):",
          0
        )

    else:
      raise newException(
        ValueError,
        "Unsupported `action`: '" & action & "'. Valid actions: list_roots, grep, read_file."
      )

    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "readonly_dir_search",
      callId: callId,
      ok: true,
      output: truncateOutput(outLines.join("\n"), cfg.maxToolOutputBytes),
      durationMs: dur
    )
  except CatchableError as exc:
    let dur = float((getMonoTime() - t0).inMicroseconds) / 1000.0
    result = ToolExecutionResult(
      toolName: "readonly_dir_search",
      callId: callId,
      ok: false,
      output: $exc.name & ": " & exc.msg,
      durationMs: dur
    )

# ------------------------------------------------------------------------------
# Tool Schema Definition Advertised to `gemma4:e4b`
# ------------------------------------------------------------------------------
proc readonlySearchToolDef*(cfg: HarnessConfig): ToolDefinition =
  var rootsPreview: seq[string] = @[]
  for r in cfg.allowedReadRoots:
    rootsPreview.add(r.replace('\\', '/'))

  ToolDefinition(
    name: "readonly_dir_search",
    description:
      "Read-only search and file inspection strictly confined to whitelisted " &
      "directories (" & rootsPreview.join(", ") & "). Any path outside the " &
      "whitelist is blocked. Actions: 'list_roots' (list allowed directories), " &
      "'grep' (search file contents for `query`, optionally filtered by `path` " &
      "and `file_pattern`), 'read_file' (read numbered lines from `path`).",
    parametersSchema: %*{
      "type": "object",
      "properties": {
        "action": {
          "type": "string",
          "enum": ["list_roots", "grep", "read_file"],
          "description": "Read-only search operation to execute."
        },
        "path": {
          "type": "string",
          "description": "Optional directory or file path within whitelisted roots (omit in 'grep' to scan all whitelisted roots)."
        },
        "query": {
          "type": "string",
          "description": "Substring to search for when `action='grep'`."
        },
        "file_pattern": {
          "type": "string",
          "description": "Optional glob pattern like '*.py', '*.nim', '*.json', or '*.md' when `action='grep'`."
        },
        "case_sensitive": {
          "type": "boolean",
          "description": "Optional case-sensitivity flag for `grep` (default false)."
        },
        "start_line": {
          "type": "integer",
          "description": "1-based start line for `read_file` (default 1)."
        },
        "end_line": {
          "type": "integer",
          "description": "1-based inclusive end line for `read_file`."
        }
      },
      "required": ["action"]
    }
  )
