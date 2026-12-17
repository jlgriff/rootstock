#!/usr/bin/env bash
set -euo pipefail

export work
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export PATH="$work:$PATH" DOCKER_HOST=ssh://deploy@host.example.com ROOTSTOCK_BIN="$work/rootstock"
cat > "$work/rootstock" <<'EOF'
#!/bin/bash
echo "$* $APP_IMAGE" >> "$work/deploys"
EOF
cat > "$work/docker" <<'EOF'
#!/bin/bash
case "$*" in
  *'config --images') echo "${PINNED_IMAGE:-$APP_IMAGE}" ;;
  *'ps -q') echo container ;;
  'inspect '*) echo sha256:previous ;;
  'image tag '*) echo "$*" > "$work/rollback" ;;
esac
EOF
cat > "$work/curl" <<'EOF'
#!/bin/bash
if [[ $APP_IMAGE == *:rollback ]]; then echo 200; else echo "$CODE"; fi
EOF
printf '#!/bin/bash\nexit 0\n' > "$work/sleep"
chmod +x "$work"/*
release=(tools/deploy-image.sh apps demo abc image.tar.gz https://demo.example.com/healthz)
CODE=200 "${release[@]}"
grep -Fx 'image tag sha256:previous rootstock-demo:rollback' "$work/rollback"
grep -Fx -- '--apps apps deploy demo rootstock-demo:abc' "$work/deploys"
if CODE=503 "${release[@]}"; then exit 1; fi
grep -Fx -- '--apps apps deploy demo rootstock-demo:rollback' "$work/deploys"
: > "$work/deploys"
if PINNED_IMAGE=old CODE=200 "${release[@]}"; then exit 1; fi
test "$(wc -l < "$work/deploys")" -eq 1
