# ==============================================================================
# nim_harnes.nimble — Package Manifest & Custom Nimble Tasks
# ==============================================================================
# Build & test commands:
#   nimble provision   -> Downloads standalone Python + Chrome + ChromeDriver
#                         via NimScript and generates compile-time binary paths.
#   nimble build       -> Compiles optimized `nim_harnes` executable.
#   nimble test        -> Compiles and runs deterministic unit & sandbox tests.
#   nimble bench       -> Runs the live `gemma4:e4b` Ollama benchmark suite.
# ==============================================================================

version       = "0.1.0"
author        = "Will Morris"
description   = "Nim-based Ollama LLM Agent Harness (gemma4:e4b) with bundled Python REPL, Headless Chrome WebDriver, Readonly Search, and Tree-Search"
license       = "MIT"
srcDir        = "src"
bin           = @["nim_harnes"]

# Pure Nim >= 2.4.2 standard library — zero external third-party Nimble packages
# required, ensuring deterministic offline/container builds and tiny binaries.
requires "nim >= 2.4.2"

task provision, "Download standalone Python + Chrome + ChromeDriver and wire compile-time paths":
  exec "nim --maxLoopIterationsVM:100000000 e scripts/provision_runtimes.nims"

task test, "Run deterministic unit, security sandbox, and runtime integration tests":
  exec "nim c -r --threads:on --path:src tests/test_harness.nim"

task bench, "Run live gemma4:e4b model benchmarks against http://192.168.0.116:11434":
  exec "nim c -d:release --threads:on -o:bin/nim_harnes src/nim_harnes.nim"
  exec "./bin/nim_harnes benchmark"
