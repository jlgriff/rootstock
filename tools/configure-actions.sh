#!/usr/bin/env bash
set -euo pipefail

repo=${1:?usage: configure-actions.sh OWNER/REPO ENVIRONMENT}
env=${2:?set the environment name}
: "${SSH_HOST:?} ${SSH_HOST_KEY:?} ${SSH_KEY_FILE:?} ${FIREWALL_ID:?} ${FIREWALL_TOKEN:?}"

# Restrict a new deployment environment to the repository's default branch.
configure_environment() {
  local endpoint="repos/$repo/environments/$env" branch
  branch=$(gh repo view "$repo" --json defaultBranchRef --jq .defaultBranchRef.name)
  if ! gh api "$endpoint" --silent 2>/dev/null; then
    gh api -X PUT "$endpoint" --silent -F 'deployment_branch_policy[protected_branches]=false' \
      -F 'deployment_branch_policy[custom_branch_policies]=true'
    gh api -X POST "$endpoint/deployment-branch-policies" --silent -f name="$branch" -f type=branch
  fi
  gh api "$endpoint/deployment-branch-policies" |
    jq -e --arg branch "$branch" '.total_count == 1 and .branch_policies[0].name == $branch and .branch_policies[0].type == "branch"' >/dev/null
}

# Keep secret values out of command arguments.
secret() {
  gh secret set "$1" --repo "$repo" --env "$env"
}

# Include only Compose configuration, never local databases, media or other files.
inventory() {
  cd "${INVENTORY_DIR:?}"
  shopt -s nullglob
  local files=(*/compose.yml */compose.override.yml */.env */rootstock.toml)
  test -f "$env/compose.yml"
  COPYFILE_DISABLE=1 tar -czf - "${files[@]}" | base64
}

configure_environment
case "$env" in
  infrastructure)
    test -f "infra/Pulumi.${PULUMI_STACK:?}.yaml"
    for name in PULUMI_STACK ROOTSTOCK_NAMESPACE ROOTSTOCK_PROJECT_ID ROOTSTOCK_STATE_BUCKET ROOTSTOCK_STATE_REGION; do
      gh variable set "$name" --repo "$repo" --env "$env" --body "${!name}"
    done
    secret STACK_CONFIG < "infra/Pulumi.$PULUMI_STACK.yaml"
    printf '%s' "${DIGITALOCEAN_TOKEN:?}" | secret DIGITALOCEAN_TOKEN
    printf '%s' "${PULUMI_CONFIG_PASSPHRASE:?}" | secret PULUMI_CONFIG_PASSPHRASE
    ;;
  podcast)
    gh variable set PODCAST_SITE --repo "$repo" --env "$env" --body "${PODCAST_SITE:?}"
    ;;
  *)
    inventory | secret ROOTSTOCK_INVENTORY
    printf '%s' "${HEALTH_URL:?}" | secret HEALTH_URL
    ;;
esac
secret SSH_PRIVATE_KEY < "$SSH_KEY_FILE"
for name in SSH_HOST SSH_HOST_KEY FIREWALL_ID FIREWALL_TOKEN; do
  printf '%s' "${!name}" | secret "$name"
done
