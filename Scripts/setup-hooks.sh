#!/usr/bin/env bash
set -euo pipefail

repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

git config core.hooksPath .githooks
echo "Configured git core.hooksPath to .githooks"

if command -v gitleaks >/dev/null 2>&1; then
  echo "gitleaks detected: $(gitleaks version)"
else
  cat >&2 <<'EOF'
warning: gitleaks is not installed yet.
Install it with: brew install gitleaks
EOF
fi
