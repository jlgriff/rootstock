# Production deployments

Use **Actions → Deploy dashboard** to release the dashboard, or call the same
[deployment workflow](../.github/workflows/deployment.yml) from an application repository.
Releases run manually on the default branch. Pull requests never deploy.

## Build first, choose where to deploy

The runner builds the caller's Dockerfile for Linux amd64. The image is tagged
`rootstock-APP:COMMIT`. The compressed image artifact is retained for one day.
In a public repository the artifact is public. Never put secrets into images.

Select **build_only** to download and promote a build from a trusted workstation without
storing production credentials in Actions. From the Rootstock checkout, substitute the run ID,
repository, app, host, inventory directory and probe URL.

```sh
set -e
repo=owner/application
run=123456
app=web
sha=$(gh run view "$run" -R "$repo" --json headSha -q .headSha)
dir=$(mktemp -d)
gh run download "$run" -R "$repo" -n "$app-$sha" -D "$dir"
cargo build --release --locked -p rootstock
DOCKER_HOST=ssh://deploy@host.example.com tools/deploy-image.sh \
  apps "$app" "$sha" "$dir/image.tar.gz" https://app.example.com/healthz 200
```

For hosted promotion, provision the environment below and leave **build_only** unchecked.
The deploy job checks out Rootstock at the reusable workflow's revision. The release script
checks routing across the inventory and requires a single Compose service with
`image: ${APP_IMAGE}` and `pull_policy: never`. Remove fixed image overrides.
It saves the running image as `rootstock-APP:rollback`, loads the artifact via Docker over SSH,
runs `rootstock deploy`, waits for Compose health and probes HTTPS. If startup or the probe
fails, the script redeploys that saved image with the current Compose configuration and
fails the job. There is no previous image on a first deployment. This does not restore data,
configuration or migrations.

## Add an application

Create a workflow in the app repository. Replace the repository and revision with a trusted
Rootstock repository and a full reviewed commit SHA. The environment is named after the app.
The optional `expected_status` defaults to `'200'`. The protected dashboard expects `'401'`
at its public URL and checks the application inside the container.

```yaml
name: Deploy web
on:
  workflow_dispatch:
    inputs:
      build_only:
        type: boolean
        default: false
permissions:
  contents: read
jobs:
  deploy:
    uses: owner/rootstock/.github/workflows/deployment.yml@REVIEWED_COMMIT_SHA
    with:
      app: web
      build_only: ${{ inputs.build_only }}
```

## Configure hosted releases on DigitalOcean

Run [configure-actions.sh](../tools/configure-actions.sh) locally once per environment. It
creates a default-branch-only GitHub environment or checks the existing policy, then writes
settings. Use a plan that supports environments for your repository visibility. Run it
only from a trusted shell, with deployment-specific credentials. Never run it in a PR.

Set these shell variables before running the script. They become environment secrets, with
the **contents** of `SSH_KEY_FILE` stored as `SSH_PRIVATE_KEY`.

| Setting | Purpose |
| --- | --- |
| `SSH_HOST` | Existing server IPv4 address |
| `SSH_HOST_KEY` | Verified OpenSSH host public key with algorithm, without hostname |
| `SSH_KEY_FILE` | Dedicated noninteractive SSH key for this deployment |
| `FIREWALL_ID` | DigitalOcean firewall attached to this server |
| `FIREWALL_TOKEN` | Dedicated token with firewall read and update scopes |

Authorize the matching public key on the host before use. App jobs use root's Docker
socket over SSH. Restrict the app key with `restrict,command="docker system dial-stdio"`
in `authorized_keys`. Docker socket access still gives effective root control. Use a
separate administrator key for Pulumi and a restricted upload key for media.

The [runner helper](../tools/with-ssh.sh) is for disposable hosted Linux runners. It starts
a temporary agent, pins the host key, queries api.ipify.org for the runner IPv4 address,
adds a single SSH /32 rule and removes it on exit. If a runner is forcibly terminated,
check for a stale rule before retrying. Never allow the entire hosted runner address range.

### Application environment

Set `HEALTH_URL` and `INVENTORY_DIR`, then run `tools/configure-actions.sh owner/application web`.
For the dashboard run `tools/configure-actions.sh owner/rootstock dashboard`.
The helper stores the HTTPS probe URL and a compressed base64 `ROOTSTOCK_INVENTORY`
secret. It includes only each app's `compose.yml`, `compose.override.yml`, `.env` and
`rootstock.toml`. Use a dedicated, reviewed deployment inventory that covers all routed
domains. Do not include unrelated app credentials. Keep the encoded archive below GitHub's
48 KB secret limit. Install host bind mounts before deploying. Repeat setup after inventory
changes. An environment named `podcast` accepts `PODCAST_SITE` instead of a Compose inventory
for a separate media-only workflow.

### Infrastructure environment

**Deploy infrastructure** manages an existing DigitalOcean stack. Use the local
[initial provisioning instructions](configuration.md#optional-cloud-infrastructure) for a new host.
Export the [backend settings](bootstrap.md#settings) including `ROOTSTOCK_PROJECT_ID`,
`PULUMI_STACK`, `PULUMI_CONFIG_PASSPHRASE` and `DIGITALOCEAN_TOKEN`. Use `rootstock:sshAgent: true`
and a matching SSH user in the ignored stack file. From the Rootstock root, run
`tools/configure-actions.sh owner/rootstock infrastructure`. The stack YAML is stored as
`STACK_CONFIG`. The backend variables and stack name are GitHub environment variables.

Run once with **apply** unchecked to preview changes. Review the preview before choosing
**apply**. The workflow uses the existing bootstrap utility to acquire and revoke temporary
state credentials. App releases never run Pulumi. Keep the AWS provisioning path local.
