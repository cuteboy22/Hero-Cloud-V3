#!/usr/bin/env bash
# Hero Cloud — one-line GitHub installer / updater
#   bash <(curl -fsSL https://raw.githubusercontent.com/USERNAME/REPO/main/install.sh)
set -Eeuo pipefail

# ── EDIT THESE TWO LINES ONCE (or pass HERO_REPO / HERO_BRANCH as environment variables) ──
REPO="${HERO_REPO:-USERNAME/REPO}"
BRANCH="${HERO_BRANCH:-main}"
FILE="${HERO_FILE:-Hero_Cloud_V3_HERO_NEXTGEN.sh}"

URL="https://raw.githubusercontent.com/${REPO}/${BRANCH}/${FILE}"
[[ ${EUID:-$(id -u)} -eq 0 ]] || { echo 'Please run as root:  sudo bash <(curl -fsSL ...)'; exit 1; }
[[ "$REPO" != 'USERNAME/REPO' ]] || { echo 'Set your GitHub repo first: HERO_REPO=youruser/yourrepo  (or edit REPO in install.sh).'; exit 1; }

if ! command -v curl >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y -qq && apt-get install -y -qq curl ca-certificates
fi

tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
echo "⬇  Downloading Hero Cloud from ${REPO}@${BRANCH} ..."
curl -fsSL --retry 5 --retry-all-errors --connect-timeout 15 "$URL" -o "$tmp" \
  || { echo "✗ Download failed: $URL  (check repo name, branch, file name, and that the repo is public)"; exit 1; }
head -n1 "$tmp" | grep -q '^#!' || { echo '✗ The downloaded file is not a script (wrong file name or private repo?).'; exit 1; }
bash -n "$tmp" || { echo '✗ The downloaded script failed its syntax check; nothing was installed.'; exit 1; }

install -d -m 0755 /etc/hero-cloud
printf '%s\n' "$URL" > /etc/hero-cloud/source
install -m 0755 "$tmp" /usr/local/bin/hero
echo '✓ Hero Cloud installed to /usr/local/bin/hero  (start it any time with:  sudo hero)'

if [[ -t 0 ]]; then exec /usr/local/bin/hero "$@"
elif [[ -r /dev/tty ]]; then exec /usr/local/bin/hero "$@" </dev/tty
else echo 'Installed. Run:  sudo hero'; fi
