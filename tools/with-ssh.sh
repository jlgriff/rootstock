#!/usr/bin/env bash
set -euo pipefail

: "${SSH_HOST:?} ${SSH_HOST_KEY:?} ${SSH_PRIVATE_KEY:?} ${FIREWALL_ID:?} ${FIREWALL_TOKEN:?}"
url="https://api.digitalocean.com/v2/firewalls/$FIREWALL_ID"
auth="Authorization: Bearer $FIREWALL_TOKEN"
added=false

# Revoke only the exact rule created for this job, including on deployment failure.
cleanup() {
  ssh-agent -k >/dev/null || true
  if [[ $added == true ]]; then
    curl -fsS --max-time 20 --retry 3 -X DELETE -H "$auth" --json "$rule" "$url/rules" >/dev/null
  fi
}

install -d -m 700 ~/.ssh
eval "$(ssh-agent -a "$HOME/.ssh/rootstock-agent" -s)" >/dev/null
trap cleanup EXIT
ssh-add - <<< "$SSH_PRIVATE_KEY"
unset SSH_PRIVATE_KEY FIREWALL_TOKEN
printf '%s %s\n' "$SSH_HOST" "$SSH_HOST_KEY" > ~/.ssh/known_hosts
export DOCKER_HOST="ssh://${SSH_USER:-root}@$SSH_HOST"

ip=$(curl -4fsS --max-time 10 https://api.ipify.org)
python3 -c 'import ipaddress, sys; assert ipaddress.IPv4Address(sys.argv[1]).is_global' "$ip"
curl -fsS --max-time 20 -H "$auth" "$url" |
  jq -e --arg ip "$ip" '[.firewall.inbound_rules[].sources.addresses[]?] | all(. != $ip and . != ($ip + "/32"))' >/dev/null
rule=$(jq -cn --arg ip "$ip/32" '{inbound_rules:[{protocol:"tcp",ports:"22",sources:{addresses:[$ip]}}]}')
curl -fsS --max-time 30 -X POST -H "$auth" --json "$rule" "$url/rules" >/dev/null
added=true
for attempt in {1..10}; do
  if nc -w 3 -z "$SSH_HOST" 22; then
    "$@"
    exit 0
  fi
  sleep 3
done
echo "SSH did not become reachable" >&2
exit 1
