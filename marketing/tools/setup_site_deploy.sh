#!/usr/bin/env bash
# One time setup for .github/workflows/deploy-site.yml.
# Run it on the computer that runs deploy.sh today:  bash marketing/tools/setup_site_deploy.sh
# It needs the "gabriel" SSH alias that deploy.sh uses, and the GitHub CLI (gh), signed in.
# It makes a new key only for this job, adds it to the server and stores it in GitHub.
# Then it starts the first deploy. It prints no key. To undo it, delete the "gothere-site-deploy" line from
# ~/.ssh/authorized_keys on the server.
set -euo pipefail

REPO="monroju/ReloApp"
SERVER="gabriel"
IP="54.152.75.2"
SITE="/var/www/gothere-landing"

command -v gh >/dev/null || { echo "Install the GitHub CLI first: https://cli.github.com"; exit 1; }
gh auth status >/dev/null || { echo "Sign in first with: gh auth login"; exit 1; }
ssh "$SERVER" true

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
ssh-keygen -q -t ed25519 -N "" -C gothere-site-deploy -f "$tmp/key"
pub=$(cat "$tmp/key.pub")

# With rrsync on the server the key can only write the site folder.
if ssh "$SERVER" "command -v rrsync >/dev/null"; then
  line="restrict,command=\"rrsync -wo $SITE\" $pub"; dest="/"
  echo "The key can only write the site folder."
else
  line="restrict $pub"; dest="$SITE/"
  echo "rrsync is not on the server, so the key can also run other commands there."
fi
printf '%s\n' "$line" | ssh "$SERVER" 'umask 077; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; cp -p ~/.ssh/authorized_keys ~/.ssh/authorized_keys.before-site-deploy; { grep -v " gothere-site-deploy$" ~/.ssh/authorized_keys || true; cat; } > ~/.ssh/authorized_keys.new && mv ~/.ssh/authorized_keys.new ~/.ssh/authorized_keys'

# The server tells us its own host key over the connection that already works.
ssh "$SERVER" 'cat /etc/ssh/ssh_host_ed25519_key.pub' | awk -v h="$IP" '{print h, $1, $2}' > "$tmp/known"
[ -s "$tmp/known" ] || { echo "Could not read the server host key."; exit 1; }

gh secret set SITE_DEPLOY_SSH_KEY -R "$REPO" < "$tmp/key"
gh secret set SITE_DEPLOY_KNOWN_HOSTS -R "$REPO" < "$tmp/known"
gh variable set SITE_DEPLOY_PATH -R "$REPO" --body "$dest"
gh workflow run deploy-site.yml -R "$REPO" --ref main
echo "Done. The first deploy has started. From now on the site deploys by itself after a merge."
