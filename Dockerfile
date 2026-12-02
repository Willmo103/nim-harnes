# ==============================================================================
# Dockerfile — Isolated Linux Build & Benchmark Environment for `nim_harnes`
# ==============================================================================
# DESIGN HIGHLIGHTS:
#   1. ZERO SYSTEM PYTHON OR SYSTEM CHROMIUM:
#      Notice `apt-get install` below does NOT install `python3` or `chromium`!
#      Instead, it installs ONLY:
#        - Minimal C toolchain (`gcc`, `libc6-dev`, `libssl-dev`) for Nim C codegen
#        - Archive/HTTPS utilities (`curl`, `ca-certificates`, `xz-utils`, `unzip`)
#        - Shared OS libraries (`libnss3`, `libgbm1`, `libasound2`, etc.) needed
#          by Google's standalone `Chrome for Testing` binary
#      All three live tool binaries (`python3`, `chrome`, `chromedriver`) are
#      downloaded as standalone portable archives by `scripts/provision_runtimes.nims`
#      into `/app/.runtimes/` and baked into `/app/bin/nim_harnes` at compile time!
#
#   2. NON-ROOT CONTAINER ISOLATION:
#      Runs benchmarks as an unprivileged `harness` user (`UID 10001`) with only
#      explicitly whitelisted fixture directories readable by `readonly_dir_search`
#      and `tree_search`.
#
#   3. HARD-CODED OLLAMA TARGET:
#      Connects outbound over Docker bridge network to `http://192.168.0.116:11434`
#      using ONLY `gemma4:e4b`.
# ==============================================================================

FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive \
    NIM_VERSION=2.4.2 \
    PATH="/opt/nim/bin:/app/bin:${PATH}"

# 1. Install minimal build deps + headless Chrome shared C libraries (NO python3, NO chromium)
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      gcc \
      libc6-dev \
      libssl-dev \
      xz-utils \
      unzip \
      tar \
      fonts-liberation \
      libasound2 \
      libatk-bridge2.0-0 \
      libatk1.0-0 \
      libcairo2 \
      libcups2 \
      libdbus-1-3 \
      libdrm2 \
      libgbm1 \
      libglib2.0-0 \
      libgtk-3-0 \
      libnspr4 \
      libnss3 \
      libpango-1.0-0 \
      libx11-6 \
      libxcb1 \
      libxcomposite1 \
      libxdamage1 \
      libxext6 \
      libxfixes3 \
      libxkbcommon0 \
      libxrandr2 \
      xdg-utils \
    && rm -rf /var/lib/apt/lists/*

# 2. Install official Nim 2.4.2 x86_64 compiler toolchain
RUN mkdir -p /opt && \
    curl -fsSL "https://nim-lang.org/download/nim-${NIM_VERSION}-linux_x64.tar.xz" -o /tmp/nim.tar.xz && \
    tar -xJf /tmp/nim.tar.xz -C /opt && \
    mv "/opt/nim-${NIM_VERSION}" /opt/nim && \
    rm -f /tmp/nim.tar.xz && \
    nim --version

WORKDIR /app

# 3. Copy NimScript runtime bundler FIRST so Docker caches the ~180MB standalone
#    Python + Chrome-for-Testing + ChromeDriver layer across source-code edits!
COPY scripts/provision_runtimes.nims /app/scripts/provision_runtimes.nims
RUN nim --maxLoopIterationsVM:100000000 e scripts/provision_runtimes.nims && \
    cat /app/.runtimes/manifest.json

# 4. Copy project sources & compile optimized `nim_harnes` binary with baked-in
#    `-d:bundledPythonBin`, `-d:bundledChromeBin`, and `-d:bundledChromeDriverBin`
COPY nim_harnes.nimble /app/nim_harnes.nimble
COPY src/ /app/src/
COPY tests/ /app/tests/

# Restore generated `nim.cfg` into `src/` and `tests/` (since `COPY src/` overwrites dir)
RUN nim --maxLoopIterationsVM:100000000 e scripts/provision_runtimes.nims && \
    mkdir -p /app/bin /app/uat && \
    nim c -d:release --threads:on -d:ssl -o:/app/bin/nim_harnes /app/src/nim_harnes.nim && \
    nim c --threads:on -d:ssl --path:/app/src -r /app/tests/test_harness.nim && \
    rm -f /app/tests/test_harness

# 5. Create unprivileged `harness` user & verify all 4 live tools via `selftest`
RUN useradd --create-home --uid 10001 --shell /bin/bash harness && \
    chown -R harness:harness /app

USER harness
RUN /app/bin/nim_harnes selftest

ENTRYPOINT ["/app/bin/nim_harnes"]
CMD ["benchmark", "--output-dir:/app/uat"]
