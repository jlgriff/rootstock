#!/usr/bin/env bash
set -euo pipefail

inventory=$1
app=$2
export APP_IMAGE="rootstock-$app:$3"
archive=$4
url=${5:?set the HTTPS health URL}
expected=${6:-200}
rootstock=${ROOTSTOCK_BIN:-target/release/rootstock}
: "${DOCKER_HOST:?select the production Docker host}"

# Verify public routing after Compose has waited for container readiness.
healthy() {
  for attempt in {1..10}; do
    code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "$url") || code=000
    if [[ $code == "$expected" ]]; then return 0; fi
    sleep 2
  done
  echo "Expected HTTP $expected, received $code" >&2
  return 1
}

compose=(docker compose --project-directory "$inventory/$app" --project-name "rootstock-$app")
"$rootstock" --apps "$inventory" deploy "$app" --dry-run
if [[ $("${compose[@]}" config --images) != "$APP_IMAGE" ]]; then
  echo 'Expected one service using APP_IMAGE' >&2
  exit 1
fi

container=$("${compose[@]}" ps -q)
if [[ -n $container ]]; then
  previous=$(docker inspect --format '{{.Image}}' "$container")
  docker image tag "$previous" "rootstock-$app:rollback"
fi
docker image load -i "$archive"
docker image inspect "$APP_IMAGE" >/dev/null
if "$rootstock" --apps "$inventory" deploy "$app" && healthy; then
  echo "Deployed $APP_IMAGE"
  exit 0
fi
if [[ -n $container ]]; then
  echo 'Restoring the previous running image' >&2
  export APP_IMAGE="rootstock-$app:rollback"
  "$rootstock" --apps "$inventory" deploy "$app"
  healthy
fi
exit 1
