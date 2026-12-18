# Unified public cloud development & research image for Daytona / Docker.
# Contains only public OS packages, CLIs, and cloud-env harness binaries — zero secrets or private repos.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive \
    UV_TOOL_BIN_DIR=/usr/local/bin \
    ELAN_HOME=/usr/local/elan \
    PATH="/usr/local/elan/bin:/usr/local/bin:/root/.local/bin:${PATH}"

# Core system tools & Python
RUN apt-get update -qq && \
    apt-get install -y -qq --no-install-recommends \
      bash \
      build-essential \
      ca-certificates \
      curl \
      fd-find \
      git \
      gnupg \
      jq \
      openssh-client \
      python3 \
      python3-pip \
      python3-venv \
      ripgrep \
      sudo \
      tmux \
      unzip \
      xz-utils \
      zstd && \
    rm -rf /var/lib/apt/lists/*

# Node.js 22 LTS
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y -qq --no-install-recommends nodejs && \
    rm -rf /var/lib/apt/lists/*

# GitHub CLI (gh)
RUN mkdir -p -m 755 /etc/apt/keyrings && \
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /etc/apt/keyrings/githubcli-archive-keyring.gpg && \
    chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list && \
    apt-get update -qq && \
    apt-get install -y -qq --no-install-recommends gh && \
    rm -rf /var/lib/apt/lists/*

# Infisical CLI
RUN curl -1sLf 'https://artifacts-cli.infisical.com/setup.deb.sh' | bash && \
    apt-get install -y -qq --no-install-recommends infisical && \
    rm -rf /var/lib/apt/lists/*

# uv (Python package & tool manager) + vastai CLI + core MCP servers (tavily, arxiv)
COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/
RUN uv tool install vastai && \
    uv tool install arxiv-mcp-server && \
    npm install -g --no-fund --no-audit --loglevel=error tavily-mcp

# Lean 4 toolchain manager (elan — downloads exact toolchain per repo lean-toolchain on demand)
RUN curl -fsSL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh \
      | sh -s -- -y --no-modify-path --default-toolchain none

# Pre-bake cloud-env harnesses (claude, codex, agy, grok) + peer-agents skill (no secrets, no private hub)
COPY . /opt/cloud-env
RUN CLOUD_ENV_HUB_URL=file:///nonexistent /opt/cloud-env/setup.sh install && \
    rm -rf /root/.cache/cloud-env /tmp/*

WORKDIR /root
CMD ["bash"]
