#!/usr/bin/env bash
# Copies marketing/landing-page to the web server. Manual fallback: the site normally deploys
# from the Mac Mini over WireGuard (launchd com.gothere.site-deploy, ~/gothere-site-deploy on the Mini),
# which polls main every 10 minutes. Needs GNU rsync (macOS openrsync does not report deletions).
# Stops before changing anything if it would delete a live file that is not in the repository.
set -euo pipefail

SRC="${SRC:-marketing/landing-page/}"
: "${HOST:?}" "${DEST:?}"
SSH_CMD="${SSH_CMD:-ssh -i $HOME/.ssh/site_deploy -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o BatchMode=yes}"

# Same exclusions as deploy.sh, plus Python cache folders.
OPTS=(-rlptz --delete --exclude=deploy.sh --exclude=nginx.conf --exclude=.DS_Store
      --exclude='*.sh' --exclude=__pycache__ -e "$SSH_CMD")

plan=$(rsync "${OPTS[@]}" --dry-run --out-format='%o %n' "$SRC" "$HOST:$DEST")
deletes=$(printf '%s\n' "$plan" | grep '^del\. ' || true)
if [ -n "$deletes" ] && [ "${ALLOW_DELETE:-false}" != "true" ]; then
  echo "::error::Nothing was published. These live files are not in the repository and would be deleted:"
  printf '%s\n' "$deletes"
  exit 1
fi
rsync "${OPTS[@]}" --out-format='%o %n' "$SRC" "$HOST:$DEST"
echo "Site published."
