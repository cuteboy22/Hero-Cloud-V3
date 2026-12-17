#!/usr/bin/env bash
# Hero-Cloud-V3 — Obsidian Next Gen dashboard, AutoFix engine, Docker, Backup, SSL, Firewall
# Hero-Cloud-V3
# Wraps the community pterodactyl-installer; not affiliated with Pterodactyl.
set -Eeuo pipefail

[[ ${EUID:-$(id -u)} -eq 0 ]] || { echo 'Please run as root: sudo bash "Hero_Cloud_V3.sh"'; exit 1; }

RED='\033[0;31m'; GREEN='\033[0;32m'; CYAN='\033[0;36m'; NC='\033[0m'
info(){ echo -e "${CYAN}$*${NC}"; }
ok(){ echo -e "${GREEN}$*${NC}"; }
die(){ echo -e "${RED}ERROR: $*${NC}" >&2; exit 1; }

# Download upstream installer quietly with a full-color spinner and automatic retries.
download_upstream_installer(){
  local destination="$1" url='https://raw.githubusercontent.com/pterodactyl-installer/pterodactyl-installer/master/install.sh'
  local log_file="${destination}.download.log" pid rc i frames='|/-\\'
  printf '\n%b  Hero-Cloud-V3 • AUTO DOWNLOAD%b\n' "$HOTPURPLE" "$NC"
  curl -fLsS --connect-timeout 20 --max-time 300 --retry 5 --retry-all-errors --retry-delay 3 \
    "$url" -o "$destination" >"$log_file" 2>&1 &
  pid=$!
  i=0
  while kill -0 "$pid" 2>/dev/null; do
    printf '\r%b  %s%b %bDownloading and preparing installer automatically...%b' \
      "$CYAN" "${frames:i%4:1}" "$NC" "$LILAC" "$NC"
    i=$((i+1)); sleep 0.12
  done
  if wait "$pid"; then rc=0; else rc=$?; fi
  if (( rc != 0 )); then
    printf '\r%b  ✗ Upstream download failed after automatic retries.%b\n' "$RED" "$NC"
    [[ -s "$log_file" ]] && tail -n 8 "$log_file"
    rm -f -- "$log_file" "$destination"
    return 1
  fi
  rm -f -- "$log_file"
  [[ -s "$destination" ]] || { echo 'Downloaded installer is empty.'; return 1; }
  bash -n "$destination" || { echo 'Downloaded upstream script failed its Bash syntax check.'; rm -f -- "$destination"; return 1; }
  printf '\r%b  ✓ Installer downloaded and validated automatically.%b\n' "$GREEN" "$NC"
}

. /etc/os-release
case "${ID:-}" in
  ubuntu) [[ "${VERSION_ID:-}" == '22.04' || "${VERSION_ID:-}" == '24.04' ]] || die 'Supported OS: Ubuntu 22.04/24.04, Debian 12/13.' ;;
  debian) [[ "${VERSION_ID:-}" == '12' || "${VERSION_ID:-}" == '13' ]] || die 'Supported OS: Ubuntu 22.04/24.04, Debian 12/13.' ;;
  *) die 'Supported OS: Ubuntu 22.04/24.04, Debian 12/13.' ;;
esac
[[ "$(dpkg --print-architecture)" == amd64 ]] || die 'This installer currently supports amd64 only.'

# Fail early with actionable diagnostics instead of allowing later menu actions to crash.
for required_cmd in apt-get dpkg systemctl curl python3 awk grep sed; do
  command -v "$required_cmd" >/dev/null 2>&1 || die "Required command '$required_cmd' is missing. Install it with: apt-get update && apt-get install -y $required_cmd"
done

# Dashboard colors and live host metrics (matches the supplied Obsidian layout).
PURPLE='\033[0;35m'; YELLOW='\033[1;33m'; DIM='\033[0;90m'; WHITE='\033[1;37m'; BLUE='\033[0;34m'; BGRED='\033[41;97m'; LILAC='\033[38;5;183m'; HOTPURPLE='\033[38;5;201m'; TEAL='\033[38;5;45m'; ORANGE='\033[38;5;208m'; PINK='\033[38;5;213m'

AUTOFIX_LOG='/var/log/hero-cloud-autofix.log'
mkdir -p /var/log
: >> "$AUTOFIX_LOG"
chmod 0600 "$AUTOFIX_LOG" 2>/dev/null || true
loading_animation(){
  local label="${1:-Working}" i frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
  if [[ ! -t 1 ]]; then printf '... %s\n' "$label"; return 0; fi
  for ((i=0;i<30;i++)); do printf '\r%b%s%b %b%s%b' "$CYAN" "${frames:i%10:1}" "$NC" "$LILAC" "$label" "$NC"; sleep 0.045; done
  printf '\r%b✓%b %s\n' "$GREEN" "$NC" "$label"
}
page_transition(){
  local frames=('✦' '✧' '⋆' '✧' '✦' '✧' '⋆' '✧' '✦') i
  [[ -t 1 ]] || return 0
  printf '\n%b' "$HOTPURPLE"
  for ((i=0;i<${#frames[@]};i++)); do printf '\r  %s  %bHero-Cloud-V3 ONLY • PAGE TRANSITION%b' "${frames[i]}" "$LILAC" "$NC"; sleep 0.055; done
  printf '%b\n' "$NC"
}
click_animation(){
  local frames=('▰' '▰▰' '▰▰▰' '▰▰▰▰' '✦ COMPLETE ✓') frame
  [[ -t 1 ]] || return 0
  printf '\n%b' "$CYAN"
  for frame in "${frames[@]}"; do printf '\r  %s  %bBUTTON ACTIVATED%b' "$frame" "$LILAC" "$NC"; sleep 0.075; done
  printf '\n'
}
run_install_animation(){
  local log_file="$1" label="${2:-Installing panel}" rc=0
  local -a pipeline_status=()
  shift 2
  : > "$log_file" || return 1
  chmod 0600 "$log_file" 2>/dev/null || true
  printf '\n%b✦ LIVE INSTALLATION: %s%b\n' "$HOTPURPLE" "$label" "$NC"
  printf '%bCOMMAND:%b ' "$LILAC" "$NC"
  printf '%q ' "$@"
  printf '\n%bLIVE COMMAND OUTPUT — streaming now (log: %s):%b\n' "$DIM" "$log_file" "$NC"
  # Do not animate over a running installer: stream every stdout/stderr line immediately.
  set +e
  "$@" 2>&1 | tee -a "$log_file"
  pipeline_status=("${PIPESTATUS[@]}")
  set -e
  rc="${pipeline_status[0]:-1}"
  if (( rc == 0 )); then
    ok "$label completed."
  else
    printf '%b✗ %s failed (exit code %s). Full output: %s%b\n' "$RED" "$label" "$rc" "$log_file" "$NC"
  fi
  return "$rc"
}
# Animate every interactive prompt after the user makes a selection/enters a value.
read(){
  local read_status=0
  if builtin read "$@"; then
    read_status=0
  else
    read_status=$?
  fi
  if (( read_status == 0 )) && [[ " $* " == *' -p '* ]]; then click_animation; fi
  return "$read_status"
}
log_fix(){ printf '[%s] %s\n' "$(date -Is)" "$*" >> "$AUTOFIX_LOG"; }
system_autofix(){
  local failed=0 svc audit
  big_panel_header 'AUTOFIX ENGINE • SYSTEM REPAIR' 'SAFE AUTOMATED DIAGNOSTICS AND KNOWN REPAIRS'
  log_fix 'Autofix scan started'
  loading_animation 'Checking package database'
  if command -v dpkg >/dev/null 2>&1; then
    audit="$(dpkg --audit 2>&1 || true)"
    if [[ -n "$audit" ]]; then
      printf '%s\n' "$audit" | tee -a "$AUTOFIX_LOG"
      dpkg --configure -a >>"$AUTOFIX_LOG" 2>&1 || failed=1
      apt-get -f install -y >>"$AUTOFIX_LOG" 2>&1 || failed=1
    else echo 'Package database: OK'; fi
  fi
  if grep -RqsE 'packages\.redis\.io' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null; then
    loading_animation 'Repairing Redis repository using signed OS packages'
    repair_redis_repo_key >>"$AUTOFIX_LOG" 2>&1 || failed=1
  fi
  loading_animation 'Refreshing package metadata'
  apt-get update -y >>"$AUTOFIX_LOG" 2>&1 || failed=1
  loading_animation 'Checking and restarting known services'
  for svc in nginx mariadb mysql redis-server pteroq wings docker cloudflared; do
    if systemctl list-unit-files "${svc}.service" --no-legend 2>/dev/null | grep -q "${svc}.service"; then
      if ! systemctl is-active --quiet "$svc"; then
        echo "Attempting restart: $svc"
        systemctl restart "$svc" >>"$AUTOFIX_LOG" 2>&1 || failed=1
      fi
      systemctl is-active --quiet "$svc" && echo "✓ $svc active" || { echo "! $svc still inactive"; failed=1; }
    fi
  done
  loading_animation 'Checking Pterodactyl cache and permissions'
  if [[ -f /var/www/pterodactyl/artisan ]] && command -v php >/dev/null 2>&1; then
    (cd /var/www/pterodactyl && php artisan config:clear && php artisan cache:clear && php artisan view:clear) >>"$AUTOFIX_LOG" 2>&1 || failed=1
    chown -R www-data:www-data /var/www/pterodactyl/storage /var/www/pterodactyl/bootstrap/cache >>"$AUTOFIX_LOG" 2>&1 || failed=1
  fi
  loading_animation 'Detecting and checking all supported panel stacks'
  panel_autofix 'ALL DETECTED PANELS' || failed=1
  echo; df -h /; systemctl --failed --no-legend 2>&1 | tee -a "$AUTOFIX_LOG" || true
  if (( failed == 0 )); then ok 'Known repair checks completed.'; log_fix 'Autofix completed'; else echo 'Some errors remain; inspect the log.'; log_fix 'Autofix unresolved issues'; fi
  echo "Detailed log: $AUTOFIX_LOG"
  read -r -p 'Press Enter to return...' _
  return "$failed"
}


big_panel_header(){
  local title="$1" subtitle="${2:-}"
  # Put the selected panel name first and visually dominant; keep the brand secondary.
  printf '\n%b╔══════════════════════════════════════════════════════════════════════╗%b\n' "$HOTPURPLE" "$NC"
  printf '%b║%b  %b%-68.68s%b%b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$title" "$NC" "$HOTPURPLE" "$NC"
  [[ -z "$subtitle" ]] || printf '%b║%b  %b%-68.68s%b%b║%b\n' "$HOTPURPLE" "$NC" "$LILAC" "$subtitle" "$NC" "$HOTPURPLE" "$NC"
  printf '%b╠══════════════════════════════════════════════════════════════════════╣%b\n' "$HOTPURPLE" "$NC"
  printf '%b║%b                         %bHero-Cloud-V3%b                          %b║%b\n' "$HOTPURPLE" "$NC" "$DIM" "$NC" "$HOTPURPLE" "$NC"
  printf '%b╚══════════════════════════════════════════════════════════════════════╝%b\n\n' "$HOTPURPLE" "$NC"
}

human_uptime(){
  local sec days hours mins
  sec="$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)"
  days=$((sec/86400)); hours=$(((sec%86400)/3600)); mins=$(((sec%3600)/60))
  if (( days > 0 )); then printf '%s days, %s hours' "$days" "$hours"; else printf '%s hours, %s minutes' "$hours" "$mins"; fi
}
cpu_usage(){
  local a b c d idle total diff
  read -r _ a b c d _ < /proc/stat
  total=$((a+b+c+d)); idle=$d
  sleep 0.15
  read -r _ a b c d _ < /proc/stat
  local total2=$((a+b+c+d)) idle2=$d
  diff=$((total2-total)); (( diff > 0 )) && printf '%s' "$(((diff-(idle2-idle))*100/diff))" || printf '0'
}
ram_usage(){ awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END {if(t>0) printf "%d", (t-a)*100/t; else print 0}' /proc/meminfo; }
network_state(){ if curl -4fsS --max-time 3 https://api.ipify.org >/dev/null 2>&1; then printf 'CONNECTED'; else printf 'OFFLINE'; fi; }

# ───────────── Hero-Cloud-V3 wordmark + dashboard (Obsidian Next Gen layout) ─────────────
declare -gA HERO_L1=([H]='█ █' [E]='███' [R]='██▄' [O]='███' [C]='███' [L]='█  ' [U]='█ █' [D]='██▄')
declare -gA HERO_L2=([H]='█ █' [E]='█  ' [R]='█ █' [O]='█ █' [C]='█  ' [L]='█  ' [U]='█ █' [D]='█ █')
declare -gA HERO_L3=([H]='███' [E]='██ ' [R]='██▀' [O]='█ █' [C]='█  ' [L]='█  ' [U]='█ █' [D]='█ █')
declare -gA HERO_L4=([H]='█ █' [E]='█  ' [R]='█ █' [O]='█ █' [C]='█  ' [L]='█  ' [U]='█ █' [D]='█ █')
declare -gA HERO_L5=([H]='█ █' [E]='███' [R]='█ █' [O]='███' [C]='███' [L]='███' [U]='███' [D]='██▀')

term_cols(){
  local c
  c="$(tput cols 2>/dev/null || printf '80')"
  [[ "$c" =~ ^[0-9]+$ ]] || c=80
  (( c > 100 )) && c=100
  printf '%s' "$c"
}
hero_row(){
  local text="$1" arr="$2" ch out='' i
  local -n ref="$arr"
  for ((i=0;i<${#text};i++)); do
    ch="${text:i:1}"
    if [[ "$ch" == ' ' ]]; then out+='   '; else out+="${ref[$ch]} "; fi
  done
  printf '%s' "$out"
}
hero_wordmark(){
  local cols pad text='Hero-Cloud-V3' row color i
  cols="$(term_cols)"; pad=$(((cols-38)/2)); (( pad < 1 )) && pad=1
  local -a arrs=(HERO_L1 HERO_L2 HERO_L3 HERO_L4 HERO_L5) colors=($'\033[1;36m' $'\033[1;36m' $'\033[38;5;141m' $'\033[38;5;141m' $'\033[1;33m')
  for i in 0 1 2 3 4; do
    row="$(hero_row "$text" "${arrs[i]}")"
    printf '%*s%b%s%b\n' "$pad" '' "${colors[i]}" "$row" "$NC"
  done
  pad=$(((cols-37)/2)); (( pad < 1 )) && pad=1
  printf '%*s%bHero-Cloud-V3 EDITION — OBSIDIAN NEXT GEN%b\n' "$pad" '' "$DIM" "$NC"
}
hr_line(){
  local n s='' i
  n=$(( $(term_cols) - 4 )); (( n < 10 )) && n=10
  for ((i=0;i<n;i++)); do s+='─'; done
  printf '  %b%s%b\n' "$DIM" "$s" "$NC"
}
pill(){ printf '\033[38;5;%sm◖\033[0m\033[48;5;%sm\033[30m %s \033[0m\033[38;5;%sm◗\033[0m' "$1" "$1" "$2" "$1"; }
short_uptime(){
  local s d h m
  s="$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)"
  d=$((s/86400)); h=$(((s%86400)/3600)); m=$(((s%3600)/60))
  if (( d > 0 )); then printf '%sd %sh' "$d" "$h"; elif (( h > 0 )); then printf '%sh %sm' "$h" "$m"; elif (( m == 1 )); then printf '1 minute'; else printf '%s minutes' "$m"; fi
}

dashboard(){
  local host up cpu ram disk net cols netcolor G W
  host="$(hostname -s 2>/dev/null || hostname)"
  up="$(short_uptime)"; cpu="$(cpu_usage)"; ram="$(ram_usage)"
  disk="$(df -P / | awk 'NR==2 {gsub(/%/,"",$5); print $5}')"
  net="$(network_state)"; cols="$(term_cols)"
  G=$'\033[38;5;84m'; W=$'\033[1;37m'
  [[ "$net" == CONNECTED ]] && netcolor="$GREEN" || netcolor="$RED"
  page_transition
  clear 2>/dev/null || true

  printf '\n  '; pill 39 "▭ ${host:0:22}"; printf ' '; pill 141 "◷ $up"
  if (( cols >= 76 )); then printf ' '; else printf '\n  '; fi
  pill 118 "▤ ${disk}%"; printf ' '; pill 51 "▣ ${cpu}% RAM ${ram}%"; printf '\n\n'

  hero_wordmark
  printf '\n'; hr_line

  printf '\n  %b●%b %bSYSTEM STATUS%b\n' "$LILAC" "$NC" "$WHITE" "$NC"
  printf '    %bCPU Usage:%b %b%s%%%b    %bRAM Usage:%b %b%s%%%b    %bNetwork:%b %b● %s%b\n' \
    "$DIM" "$NC" "$PURPLE" "$cpu" "$NC" "$DIM" "$NC" "$PURPLE" "$ram" "$NC" "$DIM" "$NC" "$netcolor" "$net" "$NC"

  printf '\n  %b▪ DEPLOYMENT & SERVICES%b\n' "$CYAN" "$NC"
  printf '  ├─ %b[1]%b %bVPS%b            ├─ %b[5]%b %bThemes%b\n'     "$W" "$NC" "$G" "$NC" "$W" "$NC" "$G" "$NC"
  printf '  ├─ %b[2]%b %bPanel%b          ├─ %b[6]%b %bSystem%b\n'     "$W" "$NC" "$G" "$NC" "$W" "$NC" "$G" "$NC"
  printf '  ├─ %b[3]%b %bWings%b          ├─ %b[7]%b %bContainer%b\n'  "$W" "$NC" "$G" "$NC" "$W" "$NC" "$G" "$NC"
  printf '  └─ %b[8]%b %b%bNew Module%b\n' "$W" "$NC" "$GREEN" $'\033[1m' "$NC"

  printf '\n  %b⚙ MAINTENANCE & TOOLS%b\n' "$PURPLE" "$NC"
  printf '  ├─ %b[4]%b %bToolbox%b        └─ %b %b[0]%b SHUTDOWN SYSTEM %b\n' "$W" "$NC" "$G" "$NC" $'\033[41;97m' $'\033[1m' $'\033[41;97m' "$NC"
  printf '  └─ %b[9]%b %bExtras%b\n\n' "$W" "$NC" "$G" "$NC"
  hr_line
}

hero_intro(){
  [[ -t 1 ]] || return 0
  clear 2>/dev/null || true
  printf '\n\n\n'
  hero_wordmark
  printf '\n'
  loading_animation 'Loading Hero Cloud modules'
  sleep 0.2
  clear 2>/dev/null || true
}


panel_menu(){
  while true; do
    page_transition; clear 2>/dev/null || true
    printf '\n%b╔══════════════════════════════════════════════════════════════╗%b\n' "$HOTPURPLE" "$NC"
    printf '%b║%b                    %bHero-Cloud-V3%b                    %b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                     %bV3 • PANEL CENTER%b                      %b║%b\n' "$HOTPURPLE" "$NC" "$LILAC" "$NC" "$HOTPURPLE" "$NC"
    printf '%b╚══════════════════════════════════════════════════════════════╝%b\n\n' "$HOTPURPLE" "$NC"
    printf '  %b[01]%b  %bMINECRAFT PANEL INSTALL CENTER%b  %b➜%b\n\n' "$CYAN" "$NC" "$GREEN" "$NC" "$LILAC" "$NC"
    printf '  %b[02]%b  %bVPS PANEL INSTALL CENTER%b        %b➜%b\n\n' "$CYAN" "$NC" "$GREEN" "$NC" "$LILAC" "$NC"
    printf '  %b[00]%b  %bBack to Home%b\n\n' "$WHITE" "$NC" "$DIM" "$NC"
    printf '%b━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━%b\n' "$LILAC" "$NC"
    read -r -p '  Select Panel Number: ' sub
    case "$sub" in
      1|01) minecraft_panel_menu ;;
      2|02) vps_panel_menu ;;
      0|00) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

minecraft_panel_menu(){
  local m
  while true; do
    page_transition; clear 2>/dev/null || true
    printf '\n%b╔══════════════════════════════════════════════════════════════════════════╗%b\n' "$HOTPURPLE" "$NC"
    printf '%b║%b              %bHero-Cloud-V3%b               %b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                    %bPANEL INSTALL CENTER%b                              %b║%b\n' "$HOTPURPLE" "$NC" "$LILAC" "$NC" "$HOTPURPLE" "$NC"
    printf '%b╚══════════════════════════════════════════════════════════════════════════╝%b\n\n' "$HOTPURPLE" "$NC"
    printf '%b  ┌─ OPEN-SOURCE / SELF-HOSTED ────────────────────────────────────────────┐%b\n' "$LILAC" "$NC"
    printf '  %b[01]%b %-25b %b[06]%b %bMCSManager%b\n' "$CYAN" "$NC" 'Pterodactyl Panel' "$CYAN" "$NC" "$GREEN" "$NC"
    printf '  %b[02]%b %-25b %b[07]%b %bAMP (CubeCoders) — LICENSED%b\n' "$CYAN" "$NC" 'Pelican Panel' "$CYAN" "$NC" "$YELLOW" "$NC"
    printf '  %b[03]%b %-25b %b[08]%b %bMulticraft — LICENSED%b\n' "$CYAN" "$NC" 'PufferPanel' "$CYAN" "$NC" "$YELLOW" "$NC"
    printf '  %b[04]%b %-25b %b[09]%b %bMineOS — LEGACY%b\n' "$CYAN" "$NC" 'Crafty Controller' "$CYAN" "$NC" "$DIM" "$NC"
    printf '  %b[05]%b %-25b %b[10]%b %bMcMyAdmin — LEGACY%b\n' "$CYAN" "$NC" 'FeatherPanel' "$CYAN" "$NC" "$DIM" "$NC"
    printf '%b  └──────────────────────────────────────────────────────────────────────┘%b\n\n' "$LILAC" "$NC"
    printf '  %b[00]%b  %bBack to Panel Center%b\n\n' "$WHITE" "$NC" "$DIM" "$NC"
    printf '%b━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━%b\n' "$LILAC" "$NC"
    read -r -p '  Select Minecraft Panel Number: ' m
    case "$m" in
      1|01) pterodactyl_manager ;;
      2|02) pelican_manager ;;
      3|03) pufferpanel_manager ;;
      4|04) crafty_manager ;;
      5|05) featherpanel_manager ;;
      6|06) mcsm_manager ;;
      7|07) amp_manager ;;
      8|08) licensed_panel_notice 'Multicraft' 'https://www.multicraft.org/site/docs/install' ;;
      9|09) mineos_manager ;;
      10) legacy_panel_notice 'McMyAdmin' 'This is a legacy/discontinued option; no maintained, verified installer is bundled.' 'https://www.mcmyadmin.com/' ;;
      0|00) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

licensed_panel_notice(){
  local title="$1" url="$2"
  coming_soon "$title — LICENSED INSTALL FLOW (OFFICIAL LICENSE REQUIRED)"
  printf 'Official information: %s\n' "$url"
  read -r -p 'Press Enter to return...' _
}
legacy_panel_notice(){
  local title="$1" message="$2" url="$3"
  coming_soon "$title — LEGACY INSTALLER"
  printf '%s\n' "$message" "Project information: $url"
  read -r -p 'Press Enter to return...' _
}

# Per-product safe repair dispatcher. It only touches detected app caches/config checks
# and restarts that product's own service; it never runs migrations or deletes user data.
restart_detected_service(){
  local svc="$1"
  if systemctl list-unit-files "${svc}.service" --no-legend 2>/dev/null | grep -q "${svc}.service"; then
    systemctl restart "${svc}.service" >>"$AUTOFIX_LOG" 2>&1 || return 1
    systemctl is-active --quiet "${svc}.service"
  fi
}
panel_autofix(){
  local title="${1:-ALL DETECTED PANELS}" failed=0 found=0 svc
  big_panel_header 'UNIVERSAL PANEL AUTOFIX' "$title • SAFE DETECT-AND-REPAIR"
  log_fix "Panel autofix started: $title"
  case "${title,,}" in
    *pterodactyl*)
      if [[ -f /var/www/pterodactyl/artisan ]]; then found=1; pterodactyl_repair || failed=1; else echo 'Pterodactyl not detected; skipped.'; fi ;;
    *pelican*)
      if [[ -d /opt/pelican ]]; then
        found=1
        if command -v docker >/dev/null 2>&1; then docker info >/dev/null 2>&1 || failed=1; docker stack services pelican 2>&1 | tee -a "$AUTOFIX_LOG" || true; else echo 'Docker missing; cannot inspect Pelican stack.'; failed=1; fi
        [[ -x /opt/pelican/deploy.sh ]] && echo 'Pelican deploy script found; automatic redeploy is intentionally not run.'
      else echo 'Pelican not detected; skipped.'; fi ;;
    *pufferpanel*)
      if dpkg -s pufferpanel >/dev/null 2>&1; then found=1; restart_detected_service pufferpanel || failed=1; else echo 'PufferPanel not detected; skipped.'; fi ;;
    *crafty*)
      if [[ -d /var/opt/minecraft/crafty ]]; then found=1; restart_detected_service crafty || failed=1; else echo 'Crafty not detected; skipped.'; fi ;;
    *featherpanel*)
      if [[ -d /var/www/featherpanel || -d /opt/featherpanel || -x /usr/local/bin/featherpanel ]]; then
        found=1
        for svc in featherpanel featherwings feather-quilld; do restart_detected_service "$svc" || failed=1; done
      else echo 'FeatherPanel not detected; skipped.'; fi ;;
    *mcsmanager*)
      if [[ -d /opt/mcsmanager ]]; then found=1; restart_detected_service mcsm-web || failed=1; restart_detected_service mcsm-daemon || failed=1; else echo 'MCSManager not detected; skipped.'; fi ;;
    *incus*|*lxc*|*vps*)
      if command -v incus >/dev/null 2>&1; then
        found=1
        incus info >>"$AUTOFIX_LOG" 2>&1 || failed=1
        incus storage list >>"$AUTOFIX_LOG" 2>&1 || failed=1
        incus network list >>"$AUTOFIX_LOG" 2>&1 || failed=1
        echo 'Incus instances and storage were not modified.'
      else echo 'Incus not detected; skipped.'; fi ;;
    *all*|*)
      local names=('Pterodactyl' 'Pelican' 'PufferPanel' 'Crafty' 'FeatherPanel' 'MCSManager' 'Incus VPS')
      for svc in "${names[@]}"; do panel_autofix "$svc" || failed=1; done
      return "$failed" ;;
  esac
  if (( found == 0 )); then echo 'No matching installed panel was found; no changes made.'; fi
  if (( failed == 0 )); then ok "$title safe checks/repairs completed."; log_fix "Panel autofix completed: $title"; else echo "$title needs manual review; see $AUTOFIX_LOG"; log_fix "Panel autofix has unresolved issues: $title"; fi
  return "$failed"
}

manager_action(){
  local title="$1" install_fn="$2" update_fn="$3" uninstall_fn="$4" status_fn="$5" action
  while true; do
    page_transition; clear 2>/dev/null || true
    printf '\n%b╔══════════════════════════════════════════════════════════════════════╗%b\n' "$HOTPURPLE" "$NC"
    printf '%b║%b  %b%-68.68s%b%b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$title" "$NC" "$HOTPURPLE" "$NC"
    printf '%b╠══════════════════════════════════════════════════════════════════════╣%b\n' "$HOTPURPLE" "$NC"
    printf '%b║%b                                                                      %b║%b\n' "$HOTPURPLE" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b       %b[1]  INSTALL%b                                                 %b║%b\n' "$HOTPURPLE" "$NC" "$GREEN" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                                                                      %b║%b\n' "$HOTPURPLE" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b       %b[2]  UPDATE%b                                                  %b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                                                                      %b║%b\n' "$HOTPURPLE" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b       %b[3]  UNINSTALL%b                                               %b║%b\n' "$HOTPURPLE" "$NC" "$RED" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                                                                      %b║%b\n' "$HOTPURPLE" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b       %b[4]  STATUS / CHECK%b                                          %b║%b\n' "$HOTPURPLE" "$NC" "$YELLOW" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b       %b[5]  AUTO FIX / REPAIR%b                                        %b║%b\n' "$HOTPURPLE" "$NC" "$GREEN" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                                                                      %b║%b\n' "$HOTPURPLE" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b       %b[0]  BACK%b                                                    %b║%b\n' "$HOTPURPLE" "$NC" "$WHITE" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                                                                      %b║%b\n' "$HOTPURPLE" "$NC" "$HOTPURPLE" "$NC"
    printf '%b╚══════════════════════════════════════════════════════════════════════╝%b\n\n' "$HOTPURPLE" "$NC"
    read -r -p '  CHOOSE ACTION: ' action
    case "$action" in
      1)
        page_transition; clear 2>/dev/null || true
        big_panel_header "$title INSTALLER" 'GUIDED INSTALLATION • Hero-Cloud-V3'
        printf '  %bINSTALL%b  %s\n' "$GREEN" "$NC" "$title"
        printf '  %bThe next page contains the setup fields for this panel.%b\n\n' "$LILAC" "$NC"
        turbo_enabled && printf '  %b⚡ TURBO MODE: fast apt • background pre-download • fast AutoFix%b\n\n' "$YELLOW" "$NC"
        click_animation
        loading_animation "Preparing $title installation"
        if run_with_autofix "$install_fn"; then :; else echo "$title installation returned an error; running panel AutoFix checks."; panel_autofix "$title" || true; echo "Full diagnostics: $AUTOFIX_LOG"; fi
        ;;
      2) loading_animation "Preparing $title update"; if run_with_autofix "$update_fn"; then :; else echo 'Update action failed even after AutoFix; returning to manager.'; fi ;;
      3) if "$uninstall_fn"; then :; else echo 'Uninstall action failed; returning to manager.'; fi ;;
      4) if "$status_fn"; then :; else echo 'Status check reported an issue.'; fi ;;
      5) if panel_autofix "$title"; then :; else echo 'AutoFix found issues it could not safely resolve.'; fi ;;
      0) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
    read -r -p 'Press Enter to return...' _
  done
}

pterodactyl_repair(){
  local failed=0 php_service
  local panel='/var/www/pterodactyl'
  [[ -f "$panel/artisan" ]] || { echo 'Pterodactyl artisan file not found; safe repair cannot continue.'; return 1; }
  install -d -m 0755 "$panel/storage" "$panel/bootstrap/cache" || return 1
  if command -v php >/dev/null 2>&1; then
    (cd "$panel" && php artisan optimize:clear) >>"$AUTOFIX_LOG" 2>&1 || failed=1
    chown -R www-data:www-data "$panel/storage" "$panel/bootstrap/cache" >>"$AUTOFIX_LOG" 2>&1 || failed=1
  else
    echo 'PHP is not installed; cannot clear the Panel cache.'; failed=1
  fi
  if command -v nginx >/dev/null 2>&1; then
    nginx -t >>"$AUTOFIX_LOG" 2>&1 || failed=1
  fi
  systemctl daemon-reload >>"$AUTOFIX_LOG" 2>&1 || true
  for php_service in $(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{print $1}'); do
    systemctl restart "$php_service" >>"$AUTOFIX_LOG" 2>&1 || failed=1
  done
  for php_service in nginx mariadb mysql redis-server pteroq; do
    if systemctl list-unit-files "${php_service}.service" --no-legend 2>/dev/null | grep -q "${php_service}.service"; then
      systemctl restart "$php_service" >>"$AUTOFIX_LOG" 2>&1 || failed=1
    fi
  done
  echo
  systemctl --no-pager --full status nginx pteroq 2>/dev/null | sed -n '1,30p' || true
  if (( failed == 0 )); then
    ok 'Pterodactyl safe repair completed. Existing database and server files were preserved.'
    log_fix 'Pterodactyl safe repair completed'
  else
    echo 'Some repair checks failed. Review /var/log/hero-cloud-autofix.log before making further changes.'
    log_fix 'Pterodactyl safe repair reported unresolved checks'
  fi
  return "$failed"
}

pterodactyl_manager(){
  manager_action 'PTERODACTYL' pterodactyl_install pterodactyl_update pterodactyl_uninstall pterodactyl_status
}
pterodactyl_install(){
  # The upstream installer only supports a fresh install. Never run it over an
  # existing Panel: detect it and repair the installed application in place.
  if [[ -f /var/www/pterodactyl/artisan ]]; then
    big_panel_header 'PTERODACTYL' 'EXISTING INSTALLATION DETECTED • SAFE AUTO-REPAIR'
    echo 'An existing Panel was found. Skipping the fresh-install script to protect its database and server data.'
    pterodactyl_repair
    return $?
  fi
  install_upstream 0
}
pterodactyl_update(){
  local panel='/var/www/pterodactyl'
  [[ -f "$panel/artisan" && -d "$panel/.git" ]] || { echo 'Pterodactyl source install or artisan file not found; refusing an unsafe update.'; return 1; }
  command -v composer >/dev/null 2>&1 || { echo 'Composer is required for the panel update.'; return 1; }
  command -v php >/dev/null 2>&1 || { echo 'PHP is required for the panel update.'; return 1; }
  echo 'This updates Pterodactyl panel code and runs database migrations. Back up the database first.'
  read -r -p 'Continue with panel update? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  cd "$panel" || return 1
  php artisan down || true
  local rc=0
  git fetch --all --tags && git pull --ff-only && \
    composer install --no-dev --optimize-autoloader --no-interaction && \
    php artisan migrate --seed --force && \
    php artisan view:clear && php artisan config:clear && php artisan cache:clear && \
    { [[ ! -f package.json ]] || { command -v yarn >/dev/null 2>&1 && yarn install --production=false --frozen-lockfile && yarn build:production; }; } || rc=$?
  if (( rc == 0 )); then
    php artisan up || rc=$?
  else
    php artisan up || true
  fi
  if (( rc == 0 )); then
    systemctl restart pteroq 2>/dev/null || true
    ok 'Pterodactyl panel update completed.'
  else
    echo "Pterodactyl update failed (exit $rc). Maintenance mode was asked to exit; inspect the output before retrying."
  fi
  return "$rc"
}
pterodactyl_uninstall(){
  local panel='/var/www/pterodactyl'
  [[ -d "$panel" ]] || { echo 'Pterodactyl panel files not found.'; return 1; }
  echo 'WARNING: this permanently deletes /var/www/pterodactyl and the Pterodactyl queue service.'
  echo 'The database, database user, Wings, server files and shared Nginx/PHP packages are NOT deleted.'
  read -r -p 'Delete the Pterodactyl panel files now? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled. Nothing was removed.'; return 0; }
  systemctl disable --now pteroq 2>/dev/null || true
  rm -f /etc/systemd/system/pteroq.service
  systemctl daemon-reload
  rm -rf -- "$panel"
  ok 'Pterodactyl panel files and pteroq service removed. Database and Wings were preserved.'
}

pterodactyl_status(){
  if [[ -f /var/www/pterodactyl/artisan ]]; then
    echo 'Panel files: FOUND'
    systemctl --no-pager --full status nginx php*-fpm pteroq 2>/dev/null | sed -n '1,35p' || true
  else echo 'Pterodactyl Panel: NOT FOUND'; fi
}

pelican_manager(){ manager_action 'PELICAN PANEL' pelican_install pelican_update pelican_uninstall pelican_status; }
pelican_install(){
  local tmp domain email profile confirm rc=0 public_ip
  if [[ -d /opt/pelican ]]; then echo 'Pelican directory already exists. Choose Update instead.'; return 1; fi

  page_transition
  clear 2>/dev/null || true
  big_panel_header 'PELICAN PANEL SETUP' 'ONE-PAGE GUIDED INSTALLATION • OFFICIAL PELICAN INSTALLER'
  printf '  %b╔══════════════════════════════════════════════════════════════════════╗%b\n' "$HOTPURPLE" "$NC"
  printf '  %b║%b                    %bPELICAN PANEL%b                                  %b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$NC" "$HOTPURPLE" "$NC"
  printf '  %b║%b              %bDOMAIN • EMAIL • AUTOMATIC SETUP%b                       %b║%b\n' "$HOTPURPLE" "$NC" "$LILAC" "$NC" "$HOTPURPLE" "$NC"
  printf '  %b╚══════════════════════════════════════════════════════════════════════╝%b\n\n' "$HOTPURPLE" "$NC"
  echo '  Domain: enter your own domain, or press Enter to use this VPS public IP.'
  echo '  Email : optional for IP-only install; required with a domain for HTTPS certificate notices.'
  echo '  Admin : create your first secure admin account later at /installer in your browser.'
  echo
  read -r -p '  DOMAIN (e.g. panel.example.com) [Enter = VPS IP]: ' domain
  domain="${domain,,}"
  if [[ -n "$domain" ]]; then
    [[ "$domain" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$ ]] || { echo 'Invalid domain format.'; return 1; }
    read -r -p '  EMAIL for HTTPS certificate: ' email
    [[ "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] || { echo 'A valid email is required when using a domain for HTTPS.'; return 1; }
  else
    email=''
    public_ip="$(curl -4fsS --max-time 10 https://api.ipify.org 2>/dev/null || true)"
    [[ "$public_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || public_ip='Public IP will be detected by Pelican installer'
  fi

  profile='production'
  echo
  printf '  %bINSTALL SUMMARY%b\n' "$LILAC" "$NC"
  printf '  Panel   : Pelican\n'
  if [[ -n "$domain" ]]; then printf '  Address : https://%s\n  Email   : %s\n' "$domain" "$email"; else printf '  Address : http://%s\n  Email   : Not required for IP-only mode\n' "$public_ip"; fi
  printf '  Profile : Production (MariaDB + Redis)\n'
  echo '  Wings   : Not selected; install Wings separately from the node setup.'
  echo
  echo '  Pre-check: Pelican requires Docker-compatible virtualization and free ports 80/443.'
  echo '  With a domain, point its DNS A record to this VPS and keep Cloudflare proxy OFF during certificate issuance.'
  read -r -p '  Press Enter to start automatic installation, or type N to cancel: ' confirm
  [[ ! "$confirm" =~ ^[Nn]$ ]] || { ok 'Installation cancelled.'; return 0; }

  tmp="$(mktemp /tmp/hero-cloud-pelican.XXXXXX.sh)"
  if ! curl -fLsS --connect-timeout 20 --max-time 300 --retry 5 --retry-all-errors --retry-delay 3 https://pelican.dev/install.sh -o "$tmp"; then
    rm -f -- "$tmp"; echo 'Pelican installer download failed after retries.'; return 1
  fi
  [[ -s "$tmp" ]] || { rm -f -- "$tmp"; echo 'Downloaded installer is empty.'; return 1; }
  bash -n "$tmp" || { rm -f -- "$tmp"; echo 'Official installer syntax validation failed; stopping safely.'; return 1; }
  loading_animation 'Preparing official Pelican installation'
  local install_log='/var/log/hero-cloud-pelican-install.log'
  if [[ -n "$domain" ]]; then
    run_install_animation "$install_log" 'Installing Pelican Panel' bash "$tmp" --domain "$domain" --email "$email" --profile "$profile" --no-wings || rc=$?
  else
    run_install_animation "$install_log" 'Installing Pelican Panel (IP mode)' bash "$tmp" --profile "$profile" --no-wings || rc=$?
  fi
  rm -f -- "$tmp"
  if (( rc != 0 )); then echo "Pelican installer exited with code $rc. Check Docker/virtualization, DNS, and ports 80/443."; return "$rc"; fi
  echo
  ok 'Pelican deployment completed. Create your secure admin account in the web installer:'
  if [[ -n "$domain" ]]; then echo "  https://$domain/installer"; else echo "  http://$public_ip/installer"; fi
  echo 'Do not use a default admin/admin password; choose a unique password.'
  return 0
}
pelican_update(){
  if [[ ! -x /opt/pelican/deploy.sh ]]; then echo 'Pelican deploy script not found at /opt/pelican/deploy.sh.'; return 1; fi
  /opt/pelican/deploy.sh
}
pelican_uninstall(){
  [[ -d /opt/pelican ]] || { echo 'Pelican installation not found.'; return 1; }
  echo 'WARNING: this removes the Pelican Docker stack and its deployment directory. Back up /opt/pelican/pelican.env and database data first.'
  read -r -p 'Uninstall Pelican and move its deployment/data directory to backup? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  docker stack rm pelican 2>/dev/null || true
  sleep 3
  local backup="/root/hero-cloud-backups/pelican-$(date +%Y%m%d-%H%M%S)"
  install -d -m 0700 "$(dirname "$backup")"
  mv /opt/pelican "$backup"
  echo "Stack removed. Deployment/data directory preserved at: $backup"
}
pelican_status(){
  if [[ -d /opt/pelican ]]; then
    docker stack services pelican 2>/dev/null || true
    echo 'Deployment directory: /opt/pelican'
  else echo 'Pelican Panel: NOT FOUND'; fi
}

pufferpanel_manager(){ manager_action 'PUFFERPANEL' pufferpanel_install pufferpanel_update pufferpanel_uninstall pufferpanel_status; }
pufferpanel_install(){
  . /etc/os-release
  case "${ID:-}:${VERSION_ID:-}" in
    ubuntu:22.04|ubuntu:24.04|debian:11) ;;
    *) echo "PufferPanel docs list Ubuntu 22.04/24.04 and Debian 10/11 as supported. This host is ${PRETTY_NAME:-unknown}; stopping rather than forcing an unsupported install."; return 1 ;;
  esac
  apt-get update || return 1
  apt-get install -y curl gnupg apt-transport-https ca-certificates || return 1
  install -d -m 0755 /etc/apt/keyrings || return 1
  local key_tmp
  key_tmp="$(mktemp)" || return 1
  if ! curl -fsSL https://packagecloud.io/pufferpanel/pufferpanel/gpgkey -o "$key_tmp"; then rm -f "$key_tmp"; echo 'Could not download PufferPanel signing key.'; return 1; fi
  if ! gpg --dearmor --yes -o /etc/apt/keyrings/pufferpanel.gpg "$key_tmp"; then rm -f "$key_tmp"; echo 'Could not install PufferPanel signing key.'; return 1; fi
  rm -f "$key_tmp"
  chmod 0644 /etc/apt/keyrings/pufferpanel.gpg
  cat > /etc/apt/sources.list.d/pufferpanel.sources <<'EOF'
X-Repolib-Name: PufferPanel
Types: deb
URIs: https://packagecloud.io/pufferpanel/pufferpanel/any/
Suites: any
Components: main
Signed-By: /etc/apt/keyrings/pufferpanel.gpg
EOF
  apt-get update || return 1
  apt-get install -y pufferpanel || return 1
  systemctl enable --now pufferpanel || return 1
  echo
  echo 'Create the first administrator account now:'
  pufferpanel user add
  echo 'PufferPanel should be available on port 8080. Configure HTTPS/reverse proxy before production use.'
}
pufferpanel_update(){
  command -v pufferpanel >/dev/null 2>&1 || { echo 'PufferPanel is not installed.'; return 1; }
  apt-get update && apt-get install --only-upgrade -y pufferpanel
  systemctl restart pufferpanel
}
pufferpanel_uninstall(){
  dpkg -s pufferpanel >/dev/null 2>&1 || { echo 'PufferPanel is not installed.'; return 1; }
  echo 'This removes the PufferPanel package. Configuration and server data directories are preserved.'
  read -r -p 'Uninstall PufferPanel package? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  systemctl disable --now pufferpanel 2>/dev/null || true
  apt-get purge -y pufferpanel
  echo 'PufferPanel package removed. /etc/pufferpanel and /var/lib/pufferpanel were preserved.'
}
pufferpanel_status(){
  if dpkg -s pufferpanel >/dev/null 2>&1; then systemctl --no-pager --full status pufferpanel || true; else echo 'PufferPanel: NOT INSTALLED'; fi
}

crafty_manager(){ manager_action 'CRAFTY CONTROLLER' crafty_install crafty_update crafty_uninstall crafty_status; }
crafty_install(){
  command -v git >/dev/null 2>&1 || { apt-get update && apt-get install -y git; }
  if [[ -d /var/opt/minecraft/crafty ]]; then echo 'Crafty directory already exists. Choose Update instead.'; return 1; fi
  local tmp
  tmp="$(mktemp -d)"
  git clone --depth 1 https://gitlab.com/crafty-controller/crafty-installer-4.0.git "$tmp/crafty-installer-4.0" || { rm -rf "$tmp"; return 1; }
  (cd "$tmp/crafty-installer-4.0" && bash ./install_crafty.sh)
  local rc=$?
  rm -rf "$tmp"
  return "$rc"
}
crafty_update(){
  [[ -x /var/opt/minecraft/crafty/update_crafty.sh ]] || { echo 'Crafty updater not found. Is Crafty installed with the official installer?'; return 1; }
  systemctl stop crafty 2>/dev/null || true
  runuser -u crafty -- /var/opt/minecraft/crafty/update_crafty.sh
  systemctl start crafty 2>/dev/null || true
}
crafty_uninstall(){
  [[ -d /var/opt/minecraft/crafty ]] || { echo 'Crafty directory not found.'; return 1; }
  echo 'This stops Crafty and preserves its files/servers in a dated backup directory.'
  read -r -p 'Uninstall Crafty and move its files to backup? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  systemctl disable --now crafty 2>/dev/null || true
  local backup="/root/hero-cloud-backups/crafty-$(date +%Y%m%d-%H%M%S)"
  install -d -m 0700 "$(dirname "$backup")"
  mv /var/opt/minecraft/crafty "$backup"
  echo "Crafty files preserved at: $backup. Review the crafty service account and unit file manually."
}
crafty_status(){
  if [[ -d /var/opt/minecraft/crafty ]]; then systemctl --no-pager --full status crafty 2>/dev/null || true; echo 'Crafty files: FOUND'; else echo 'Crafty Controller: NOT FOUND'; fi
}

featherpanel_manager(){ manager_action 'FEATHERPANEL' featherpanel_install featherpanel_update featherpanel_uninstall featherpanel_status; }
featherpanel_install(){
  if [[ -d /opt/featherpanel || -f /usr/local/bin/featherpanel ]]; then echo 'A possible FeatherPanel installation already exists. Check Status first.'; return 0; fi
  echo 'FeatherPanel official interactive installer will run as root.'
  echo 'Supported OS listed by its docs include Ubuntu 22.04/24.04 and Debian 11/12/13.'
  read -r -p 'Continue with official installer? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  local tmp rc
  tmp="$(mktemp)"
  if ! curl -fsSL https://get.featherpanel.com/installer.sh -o "$tmp"; then rm -f "$tmp"; echo 'Download failed.'; return 0; fi
  echo 'Downloaded official installer. Review source: https://featherpanel.com/docs/'
  if bash "$tmp"; then rc=0; else rc=$?; fi
  rm -f "$tmp"
  (( rc == 0 )) || echo "FeatherPanel installer exited with code $rc."
  return 0
}
featherpanel_update(){
  [[ -d /var/www/featherpanel || -d /opt/featherpanel || -x /usr/local/bin/featherpanel ]] || { echo 'FeatherPanel installation not detected.'; return 1; }
  echo 'The official installer will update the FeatherPanel panel. Back up first; migrations may change the database.'
  read -r -p 'Run official FeatherPanel panel update? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  local tmp rc
  tmp="$(mktemp)"
  curl -fsSL https://get.featherpanel.com/installer.sh -o "$tmp" || { rm -f "$tmp"; echo 'Download failed.'; return 1; }
  if env FP_COMPONENT=panel FP_ACTION=update bash "$tmp"; then rc=0; else rc=$?; fi
  rm -f "$tmp"
  return "$rc"
}
featherpanel_uninstall(){
  [[ -d /var/www/featherpanel || -d /opt/featherpanel || -x /usr/local/bin/featherpanel ]] || { echo 'FeatherPanel installation not detected.'; return 1; }
  echo 'WARNING: the official FeatherPanel panel uninstaller can delete Docker volumes and panel data.'
  echo 'Back up anything needed before continuing. Wings/Quilld may be separate components.'
  read -r -p 'Run official FeatherPanel panel uninstall? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  local tmp rc
  tmp="$(mktemp)"
  curl -fsSL https://get.featherpanel.com/installer.sh -o "$tmp" || { rm -f "$tmp"; echo 'Download failed.'; return 1; }
  if env FP_COMPONENT=panel FP_ACTION=uninstall bash "$tmp"; then rc=0; else rc=$?; fi
  rm -f "$tmp"
  return "$rc"
}

featherpanel_status(){
  local found=0
  for svc in featherpanel featherwings feather-quilld; do
    if systemctl list-unit-files "${svc}.service" --no-legend 2>/dev/null | grep -q .; then systemctl --no-pager --full status "${svc}.service" 2>/dev/null | sed -n '1,14p' || true; found=1; fi
  done
  [[ -d /opt/featherpanel ]] && { echo 'Found /opt/featherpanel'; found=1; }
  (( found )) || echo "No known FeatherPanel path/service detected. Check the installer selected paths."
}

mcsm_manager(){ manager_action 'MCSMANAGER' mcsm_install mcsm_update mcsm_uninstall mcsm_status; }
mcsm_install(){
  if systemctl list-unit-files mcsm-web.service --no-legend 2>/dev/null | grep -q . || [[ -d /opt/mcsmanager ]]; then echo 'MCSManager already appears to be installed. Choose Status or Update.'; return 0; fi
  echo 'MCSManager official Linux setup script will be downloaded and run as root.'
  echo 'The official script installs the web and daemon services.'
  read -r -p 'Continue? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  local tmp rc
  tmp="$(mktemp)"
  if ! curl -fsSL https://script.mcsmanager.com/setup.sh -o "$tmp"; then rm -f "$tmp"; echo 'Download failed.'; return 0; fi
  if bash "$tmp"; then rc=0; else rc=$?; fi
  rm -f "$tmp"
  (( rc == 0 )) || echo "MCSManager installer exited with code $rc."
  return 0
}
mcsm_update(){
  if ! systemctl list-unit-files mcsm-web.service --no-legend 2>/dev/null | grep -q .; then echo 'MCSManager one-click service installation not detected.'; return 0; fi
  echo 'Official updater is the same setup script; back up /opt/mcsmanager/web/data and daemon/data first.'
  read -r -p 'Have you made backups and continue? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  local tmp rc
  tmp="$(mktemp)"
  if ! curl -fsSL https://script.mcsmanager.com/setup.sh -o "$tmp"; then rm -f "$tmp"; echo 'Download failed.'; return 0; fi
  if bash "$tmp"; then rc=0; else rc=$?; fi
  rm -f "$tmp"
  (( rc == 0 )) || echo "MCSManager updater exited with code $rc."
  return 0
}
mcsm_uninstall(){
  local found=0
  systemctl list-unit-files mcsm-web.service mcsm-daemon.service --no-legend 2>/dev/null | grep -q . && found=1
  [[ -d /opt/mcsmanager ]] && found=1
  (( found )) || { echo 'MCSManager installation not detected.'; return 1; }
  echo 'WARNING: this removes /opt/mcsmanager, including data stored inside that directory.'
  echo 'Back up server files/configuration first. Other locations and shared Node.js packages are not removed.'
  read -r -p 'Completely remove the MCSManager installation directory and services? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  systemctl disable --now mcsm-web.service mcsm-daemon.service 2>/dev/null || true
  rm -f /etc/systemd/system/mcsm-web.service /etc/systemd/system/mcsm-daemon.service
  systemctl daemon-reload
  rm -rf -- /opt/mcsmanager
  ok 'MCSManager services and /opt/mcsmanager removed.'
}

mcsm_status(){
  systemctl --no-pager --full status mcsm-web.service mcsm-daemon.service 2>/dev/null | sed -n '1,45p' || true
  [[ -d /opt/mcsmanager ]] && echo 'Install directory: /opt/mcsmanager' || true
  echo 'Default web port documented by MCSManager: 23333; daemon port: 24444.'
}

platform_manager(){
  local id="$1" title="$2" capability="$3" requirement="$4" official="$5" action
  while true; do
    page_transition; clear 2>/dev/null || true
    printf '\n%b╔══════════════════════════════════════════════════════════════════════╗%b\n' "$HOTPURPLE" "$NC"
    printf '%b║%b  %b%-68.68s%b%b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$title" "$NC" "$HOTPURPLE" "$NC"
    printf '%b╠══════════════════════════════════════════════════════════════════════╣%b\n' "$HOTPURPLE" "$NC"
    printf '  Capability: %s\n  Host requirement: %s\n  Official docs: %s\n\n' "$capability" "$requirement" "$official"
    echo '  [1] INSTALL / DEPLOY GUIDE'
    echo '  [2] UPDATE CHECK'
    echo '  [3] UNINSTALL GUIDE'
    echo '  [4] STATUS / COMPATIBILITY CHECK'
    echo '  [0] BACK'
    read -r -p '  CHOOSE ACTION: ' action
    case "$action" in
      1)
        echo
        echo "${title} deployment requirements:"
        echo "- $requirement"
        echo "- Review the official documentation before changing the host."
        echo '- This build does not contain a verified unattended installer for this platform.'
        echo '- No packages, partitions, network settings, or existing VPS data will be changed.'
        echo "Official deployment guide: $official"
        ;;
      2)
        echo
        echo 'Automatic application update is not configured for this platform in this build.'
        echo 'Use the vendor-supported update procedure from its official documentation.'
        echo "Documentation: $official"
        ;;
      3)
        echo
        echo 'Safe uninstall is not automated for this platform.'
        echo 'Do not remove packages or storage blindly: this may destroy running VPS disks and metadata.'
        echo "Use the official removal / migration procedure: $official"
        ;;
      4)
        echo
        echo "Platform: $title"
        echo "Capability: $capability"
        echo "Host requirement: $requirement"
        printf 'Architecture: '; dpkg --print-architecture 2>/dev/null || uname -m
        printf 'Virtualization flags: '
        if grep -qm1 -E '(vmx|svm)' /proc/cpuinfo 2>/dev/null; then echo 'CPU virtualization flag visible'; else echo 'Not visible (nested virtualization may be unavailable)'; fi
        printf 'KVM device: '; [[ -e /dev/kvm ]] && echo 'available' || echo 'not present'
        printf 'Current hypervisor hints: '; systemd-detect-virt 2>/dev/null || echo 'unknown'
        ;;
      0) return 0 ;;
      *) echo 'Invalid option.' ;;
    esac
    echo
    read -r -p 'Press Enter to return to manager...' _
  done
}

vps_panel_menu(){
  local page=1 v
  while true; do
    page_transition; clear 2>/dev/null || true
    printf '\n%b╔════════════════════════════════════════════════════════════════════╗%b\n' "$HOTPURPLE" "$NC"
    printf '%b║%b                 %bHero-Cloud-V3%b                     %b║%b\n' "$HOTPURPLE" "$NC" "$CYAN" "$NC" "$HOTPURPLE" "$NC"
    printf '%b║%b                 %bV P S   P A N E L   C E N T E R%b               %b║%b\n' "$HOTPURPLE" "$NC" "$LILAC" "$NC" "$HOTPURPLE" "$NC"
    printf '%b╚════════════════════════════════════════════════════════════════════╝%b\n\n' "$HOTPURPLE" "$NC"
    printf '  %bPAGE %s / 2 — CHOOSE A PLATFORM%b\n\n' "$LILAC" "$page" "$NC"
    if [[ "$page" == 1 ]]; then
      printf '  %b[1]%b Incus                 — LXC / system containers + VMs\n' "$CYAN" "$NC"
      printf '  %b[2]%b Proxmox VE            — KVM + LXC (bare-metal host)\n' "$CYAN" "$NC"
      printf '  %b[3]%b OpenNebula            — Cloud / multi-node manager\n' "$CYAN" "$NC"
      printf '  %b[4]%b Virtualizor           — KVM / LXC (license required)\n' "$CYAN" "$NC"
      printf '  %b[5]%b SolusVM               — KVM / LXC (license required)\n' "$CYAN" "$NC"
      printf '  %b[6]%b VirtFusion            — KVM / LXC (license required)\n' "$CYAN" "$NC"
      echo
      printf '  %b[N]%b NEXT PAGE     %b[0]%b BACK TO PANEL CENTER\n' "$GREEN" "$NC" "$WHITE" "$NC"
    else
      printf '  %b[7]%b OpenStack             — KVM / cloud infrastructure\n' "$CYAN" "$NC"
      printf '  %b[8]%b Apache CloudStack     — KVM / cloud infrastructure\n' "$CYAN" "$NC"
      printf '  %b[9]%b XCP-ng                — Xen hypervisor (bare metal)\n' "$CYAN" "$NC"
      printf '  %b[10]%b Xen Orchestra         — XCP-ng management\n' "$CYAN" "$NC"
      printf '  %b[11]%b Harvester             — KVM / HCI (bare metal cluster)\n' "$CYAN" "$NC"
      printf '  %b[12]%b oVirt                 — KVM virtualization manager\n' "$CYAN" "$NC"
      echo
      printf '  %b[P]%b PREVIOUS PAGE %b[0]%b BACK TO PANEL CENTER\n' "$GREEN" "$NC" "$WHITE" "$NC"
    fi
    printf '\n%b━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━%b\n' "$LILAC" "$NC"
    read -r -p '  Select option: ' v
    case "$v" in
      n|N) page=2 ;;
      p|P) page=1 ;;
      1|01) incus_manager ;;
      2|02) platform_manager 2 'PROXMOX VE' 'KVM + LXC' 'Dedicated bare-metal server; installer normally replaces the host OS. Not a regular VPS app.' 'https://pve.proxmox.com/pve-docs/' ;;
      3|03) platform_manager 3 'OPENNEBULA' 'KVM-based cloud; optional LXC integrations' 'Multiple prepared nodes are recommended; networking, storage and database planning required.' 'https://docs.opennebula.io/' ;;
      4|04) platform_manager 4 'VIRTUALIZOR' 'KVM + LXC (depends on supported edition/configuration)' 'Supported clean Linux host and a valid commercial license; check vendor OS matrix.' 'https://www.virtualizor.com/docs/' ;;
      5|05) platform_manager 5 'SOLUSVM' 'KVM / LXC depending on product version' 'Supported clean server OS, master/slave architecture as applicable, and valid license.' 'https://docs.solusvm.com/' ;;
      6|06) platform_manager 6 'VIRTFUSION' 'KVM virtualization management' 'Supported host OS, virtualization-capable node and valid license/subscription.' 'https://docs.virtfusion.com/' ;;
      7|07) platform_manager 7 'OPENSTACK' 'KVM compute / cloud infrastructure' 'Multi-node or carefully planned all-in-one deployment; substantial RAM, networking and storage.' 'https://docs.openstack.org/' ;;
      8|08) platform_manager 8 'APACHE CLOUDSTACK' 'KVM and other supported hypervisors' 'Management server plus compatible hypervisor hosts; network and storage design required.' 'https://docs.cloudstack.apache.org/' ;;
      9|09) platform_manager 9 'XCP-NG' 'Xen hypervisor (not KVM)' 'Dedicated bare-metal server; installation is performed from bootable ISO and replaces host OS.' 'https://docs.xcp-ng.org/' ;;
      10) platform_manager 10 'XEN ORCHESTRA' 'Management for XCP-ng (not a hypervisor)' 'A separate supported Linux appliance/VM or source deployment connected to XCP-ng hosts.' 'https://docs.xen-orchestra.com/' ;;
      11) platform_manager 11 'HARVESTER' 'KVM / Kubernetes HCI' 'Bare-metal nodes with supported hardware; cluster deployment and disk/network planning required.' 'https://docs.harvesterhci.io/' ;;
      12) platform_manager 12 'OVIRT' 'KVM virtualization manager' 'Supported host OS and engine/host architecture; verify current project maintenance and OS matrix.' 'https://www.ovirt.org/documentation/' ;;
      0|00) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

incus_uninstall(){
  local installed=0
  command -v incus >/dev/null 2>&1 && installed=1
  dpkg -s incus >/dev/null 2>&1 && installed=1
  dpkg -s incus-client >/dev/null 2>&1 && installed=1
  dpkg -s incus-base >/dev/null 2>&1 && installed=1
  (( installed )) || { echo 'Incus installation not detected.'; return 1; }
  echo 'DANGER: this removes Incus packages AND all Incus instances, snapshots, images and storage data on this host.'
  echo 'Export anything you need before proceeding. This cannot be undone.'
  read -r -p 'Permanently uninstall Incus and erase its local data? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled. No Incus data was removed.'; return 0; }
  if command -v incus >/dev/null 2>&1; then incus admin shutdown 2>/dev/null || true; fi
  systemctl disable --now incus.service incus.socket incus-user.service 2>/dev/null || true
  if command -v snap >/dev/null 2>&1 && snap list incus >/dev/null 2>&1; then snap remove incus --purge || return 1; fi
  apt-get purge -y incus incus-client incus-base 2>/dev/null || true
  rm -rf -- /var/lib/incus /var/log/incus /etc/incus
  systemctl daemon-reload
  ok 'Incus packages and local instance data removed.'
}

incus_install(){
  if command -v incus >/dev/null 2>&1; then
    echo 'Incus is already installed.'; incus version; return 0
  fi
  local arch virt
  arch="$(dpkg --print-architecture 2>/dev/null || true)"
  [[ "$arch" == amd64 ]] || { echo 'This Incus install path currently supports amd64 only.'; return 1; }
  virt="$(systemd-detect-virt 2>/dev/null || true)"
  if [[ "$virt" == lxc || "$virt" == openvz ]]; then
    echo 'This host is itself an LXC/OpenVZ container. Nested Incus is not enabled here.'
    echo 'Use a KVM VPS with nested virtualization or a dedicated host.'; return 1
  fi
  echo 'This will install Incus packages. It will not create VPS instances yet.'
  read -r -p 'Continue with APT installation? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }
  apt-get update || return 1
  if ! apt-cache show incus >/dev/null 2>&1; then
    echo 'Incus package is not available in the configured repositories for this OS.'
    echo 'Add the official repository for your distribution using the current Incus documentation, then retry.'
    echo 'https://linuxcontainers.org/incus/docs/main/installing/'
    return 1
  fi
  DEBIAN_FRONTEND=noninteractive apt-get install -y incus incus-base incus-client || return 1
  if systemctl list-unit-files incus.service --no-legend 2>/dev/null | grep -q '^incus.service'; then
    systemctl enable --now incus.service || { echo 'Incus package installed, but its service failed to start. Check: journalctl -u incus -n 80 --no-pager'; return 1; }
  fi
  echo 'Incus packages installed. Next, configure storage and networking with: incus admin init'
}
incus_update(){
  command -v incus >/dev/null 2>&1 || { echo 'Incus is not installed.'; return 1; }
  apt-get update && apt-get install --only-upgrade -y incus incus-base incus-client
}
incus_status(){
  if command -v incus >/dev/null 2>&1; then incus version; incus info 2>/dev/null || true; else echo 'Incus is not installed.'; fi
  printf 'KVM device: '; [[ -e /dev/kvm ]] && echo available || echo unavailable
}
incus_manager(){
  manager_action 'INCUS — LXC / SYSTEM CONTAINERS' incus_install incus_update incus_uninstall incus_status
}

vps_menu(){
  page_transition; clear 2>/dev/null || true
  big_panel_header 'LXC VPS CREATOR' 'REAL INCUS CONTAINER DEPLOYMENT'
  command -v incus >/dev/null 2>&1 || {
    echo 'Incus is not installed. This VPS module creates real Incus/LXC containers (not KVM VMs).'
    echo 'Install and initialize Incus first, then open this option again.'
    read -r -p 'Press Enter to return...' _; return 0;
  }
  incus info >/dev/null 2>&1 || {
    echo 'Incus server is not ready. Run: incus admin init'
    read -r -p 'Press Enter to return...' _; return 0;
  }
  incus storage list --format csv 2>/dev/null | grep -q . || {
    echo 'No Incus storage pool found. Configure storage with: incus admin init'
    read -r -p 'Press Enter to return...' _; return 0;
  }
  incus network list --format csv 2>/dev/null | grep -q . || {
    echo 'No Incus network found. Configure a managed bridge with: incus admin init'
    read -r -p 'Press Enter to return...' _; return 0;
  }

  big_panel_header 'SELECT VPS OPERATING SYSTEM' 'CHOOSE YOUR LINUX IMAGE'
  printf '  %b[01]  UBUNTU 24.04 LTS%b\n' "$LILAC" "$NC"
  printf '  %b[02]  UBUNTU 22.04 LTS%b\n' "$LILAC" "$NC"
  printf '  %b[03]  DEBIAN 13%b\n' "$LILAC" "$NC"
  printf '  %b[04]  DEBIAN 12%b\n' "$LILAC" "$NC"
  printf '  %b[00]  BACK TO HOME%b\n\n' "$WHITE" "$NC"
  read -r -p 'OS: ' os_choice
  case "$os_choice" in
    1) image='images:ubuntu/24.04' ;;
    2) image='images:ubuntu/22.04' ;;
    3) image='images:debian/13' ;;
    4) image='images:debian/12' ;;
    0) return 0 ;;
    *) echo 'Invalid OS selection.'; read -r -p 'Press Enter...' _; return 0 ;;
  esac

  read -r -p 'VPS name (letters, numbers, hyphen): ' name
  [[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{1,30}$ ]] || { echo 'Invalid VPS name.'; read -r -p 'Press Enter...' _; return 0; }
  if incus list --format csv -c n | grep -Fxq "$name"; then
    echo 'That VPS name already exists.'; read -r -p 'Press Enter...' _; return 0
  fi
  read -r -p 'RAM in GiB (e.g. 2): ' ram
  [[ "$ram" =~ ^[1-9][0-9]?$ ]] || { echo 'Enter RAM as a whole number from 1 to 99 GiB.'; read -r -p 'Press Enter...' _; return 0; }
  read -r -p 'CPU cores (e.g. 2): ' cpu
  [[ "$cpu" =~ ^[1-9][0-9]?$ ]] || { echo 'Enter CPU cores as a whole number from 1 to 99.'; read -r -p 'Press Enter...' _; return 0; }

  echo
  printf 'OS: %s\nName: %s\nRAM: %s GiB\nCPU: %s cores\n' "$image" "$name" "$ram" "$cpu"
  echo 'This creates an Incus/LXC container, not a KVM virtual machine.'
  read -r -p 'Create and start this VPS? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; read -r -p 'Press Enter...' _; return 0; }

  info 'Creating and starting the LXC VPS...'
  if ! incus init "$image" "$name"; then
    echo 'VPS creation failed. Check Incus image access and storage.'
    read -r -p 'Press Enter...' _; return 0
  fi
  if ! incus config set "$name" limits.memory "${ram}GiB" ||
     ! incus config set "$name" limits.cpu "$cpu"; then
    echo 'Could not apply resource limits. Removing the incomplete VPS.'
    incus delete -f "$name" >/dev/null 2>&1 || true
    read -r -p 'Press Enter...' _; return 0
  fi
  if ! incus start "$name"; then
    echo 'VPS was created but could not start. It has been left stopped for inspection.'
    read -r -p 'Press Enter...' _; return 0
  fi
  ok "VPS $name is running."
  echo
  echo 'Container IP address:'
  incus list "$name" --format table
  echo
  echo 'Root access (opens a root shell inside the VPS):'
  printf '  incus exec %q -- bash\n' "$name"
  echo
  echo 'Note: the default Incus bridge usually provides a private/NAT IP, not a public IPv4.'
  echo 'Public access requires a routed IP or explicit network/port configuration.'
  read -r -p 'Press Enter to return to dashboard...' _
}

coming_soon(){ printf '\n%b%s%b\n' "$YELLOW" "$*" "$NC"; echo 'This option needs a supported upstream release or official license.'; }

module_notice(){
  local name="$1"
  printf '\n%b%s%b\n' "$CYAN" "$name" "$NC"
  echo 'This menu entry is displayed in the Hero Cloud dashboard, but its module is not implemented in this installer build yet.'
  echo 'No changes were made to your server.'
  read -r -p 'Press Enter to return to dashboard...' _
}

repair_redis_repo_key(){
  # The Redis vendor key endpoint can return HTTP 403 in some regions/networks.
  # Redis is available from Ubuntu/Debian repositories, so prefer the signed
  # distro package rather than weakening APT or leaving a broken third-party repo.
  local stamp backup_dir changed
  if ! grep -RqsE 'packages\.redis\.io' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null; then
    return 0
  fi
  loading_animation 'Repairing Redis APT source (secure distro fallback)'
  stamp="$(date +%Y%m%d-%H%M%S)"
  backup_dir="/root/hero-cloud-backups/apt-redis-$stamp"
  install -d -m 0700 "$backup_dir" || return 1
  python3 - "$backup_dir" <<'PY_DISABLE_REDIS'
from pathlib import Path
import shutil, sys
backup = Path(sys.argv[1])
files = [Path('/etc/apt/sources.list')]
files += list(Path('/etc/apt/sources.list.d').glob('*.list'))
files += list(Path('/etc/apt/sources.list.d').glob('*.sources'))
for path in files:
    if not path.is_file():
        continue
    original = path.read_text(errors='replace')
    if 'packages.redis.io' not in original:
        continue
    shutil.copy2(path, backup / path.name)
    if path.suffix == '.sources':
        # Disable only Redis deb822 stanzas; leave all other repositories intact.
        chunks = original.split('\n\n')
        out = []
        for chunk in chunks:
            if 'packages.redis.io' in chunk:
                import re
                if re.search(r'(?im)^Enabled\s*:', chunk):
                    chunk = re.sub(r'(?im)^Enabled\s*:.*$', 'Enabled: no', chunk)
                else:
                    chunk = chunk.rstrip() + '\nEnabled: no'
            out.append(chunk)
        updated = '\n\n'.join(out)
    else:
        updated = ''.join(
            ('# disabled by Hero-Cloud-V3: ' + line) if 'packages.redis.io' in line and not line.lstrip().startswith('#') else line
            for line in original.splitlines(keepends=True)
        )
    path.write_text(updated)
PY_DISABLE_REDIS
  if ! apt-get update -y; then
    echo 'APT update still failed after disabling the Redis vendor repository.'
    echo "Redis source backup: $backup_dir"
    return 1
  fi
  if ! apt-get install -y redis-server; then
    echo 'Could not install Redis from the operating-system repository.'
    echo "Redis source backup: $backup_dir"
    return 1
  fi
  systemctl enable --now redis-server >/dev/null 2>&1 || {
    echo 'Redis package installed, but redis-server could not be started.'
    journalctl -u redis-server -n 25 --no-pager 2>/dev/null || true
    return 1
  }
  log_fix "Disabled inaccessible Redis vendor repo; installed distro Redis. Backup: $backup_dir"
  ok 'Redis APT issue repaired using the signed OS repository.'
}

activate_pterodactyl_services(){
  local mode="${1:-direct}" unit found=0 failed=0
  printf '\n%bACTIVATING PTERODACTYL SERVICES%b\n' "$HOTPURPLE" "$NC"
  systemctl daemon-reload || failed=1
  for unit in nginx redis-server pteroq; do
    if systemctl list-unit-files "${unit}.service" --no-legend 2>/dev/null | grep -q "${unit}.service"; then
      printf '\n%b$ systemctl enable --now %s%b\n' "$CYAN" "$unit" "$NC"
      systemctl enable --now "$unit" || failed=1
    else
      printf '  %-14s unit not found yet\n' "$unit"
      [[ "$unit" == pteroq ]] && failed=1
    fi
  done
  for unit in mariadb mysql; do
    if systemctl list-unit-files "${unit}.service" --no-legend 2>/dev/null | grep -q "${unit}.service"; then
      found=1
      printf '\n%b$ systemctl enable --now %s%b\n' "$CYAN" "$unit" "$NC"
      systemctl enable --now "$unit" || failed=1
      break
    fi
  done
  (( found == 1 )) || { echo '  No MariaDB/MySQL service unit found.'; failed=1; }
  found=0
  while IFS= read -r unit; do
    [[ -n "$unit" ]] || continue
    found=1
    printf '\n%b$ systemctl enable --now %s%b\n' "$CYAN" "$unit" "$NC"
    systemctl enable --now "$unit" || failed=1
  done < <(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{print $1}')
  (( found == 1 )) || { echo '  No PHP-FPM service unit found.'; failed=1; }
  if [[ "$mode" == tunnel ]]; then
    if systemctl list-unit-files cloudflared.service --no-legend 2>/dev/null | grep -q cloudflared.service; then
      printf '\n%b$ systemctl enable --now cloudflared%b\n' "$CYAN" "$NC"
      systemctl enable --now cloudflared || failed=1
    else
      echo '  cloudflared service not found; check Tunnel setup.'
      failed=1
    fi
  fi
  return "$failed"
}

show_pterodactyl_install_summary(){
  local domain="$1" email="$2" password="$3" url="$4" mode="${5:-direct}"
  local unit state php_count=0 db_found=0 db_active=0 active=1
  printf '\n%b╔══════════════════════════════════════════════════════════════════════╗%b\n' "$GREEN" "$NC"
  printf '%b║%b                 %bPTERODACTYL INSTALLATION RESULT%b                 %b║%b\n' "$GREEN" "$NC" "$WHITE" "$NC" "$GREEN" "$NC"
  printf '%b╚══════════════════════════════════════════════════════════════════════╝%b\n' "$GREEN" "$NC"
  printf '  Panel URL : %s\n' "$url"
  printf '  Domain    : %s\n' "$domain"
  printf '  Email     : %s\n' "$email"
  printf '  Password  : %s\n' "$password"
  printf '\n  %bSERVICE STATUS%b\n' "$LILAC" "$NC"
  for unit in nginx redis-server pteroq; do
    state="$(systemctl is-active "${unit}.service" 2>/dev/null || true)"
    printf '  %-14s %s\n' "$unit" "${state:-not-found}"
    [[ "$state" == active ]] || active=0
  done
  for unit in mariadb mysql; do
    if systemctl list-unit-files "${unit}.service" --no-legend 2>/dev/null | grep -q "${unit}.service"; then
      db_found=1
      state="$(systemctl is-active "${unit}.service" 2>/dev/null || true)"
      printf '  %-14s %s\n' "$unit" "${state:-unknown}"
      [[ "$state" == active ]] && db_active=1
    fi
  done
  (( db_found == 1 && db_active == 1 )) || active=0
  while IFS= read -r unit; do
    [[ -n "$unit" ]] || continue
    php_count=$((php_count+1))
    state="$(systemctl is-active "$unit" 2>/dev/null || true)"
    printf '  %-14s %s\n' "$unit" "${state:-unknown}"
    [[ "$state" == active ]] || active=0
  done < <(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{print $1}')
  (( php_count > 0 )) || { printf '  %-14s %s\n' 'PHP-FPM' 'not-found'; active=0; }
  if systemctl list-unit-files wings.service --no-legend 2>/dev/null | grep -q wings.service; then
    state="$(systemctl is-active wings.service 2>/dev/null || true)"
    printf '  %-14s %s\n' 'wings' "${state:-unknown}"
  fi
  if [[ "$mode" == tunnel ]]; then
    state="$(systemctl is-active cloudflared.service 2>/dev/null || true)"
    printf '  %-14s %s\n' 'cloudflared' "${state:-not-found}"
    [[ "$state" == active ]] || active=0
  fi
  if [[ -f /var/www/pterodactyl/artisan ]]; then
    printf '  %-14s %s\n' 'Panel files' 'FOUND'
  else
    printf '  %-14s %s\n' 'Panel files' 'MISSING'
    active=0
  fi
  if (( active == 1 )); then
    printf '\n  %bSTATUS: ACTIVE%b\n' "$GREEN" "$NC"
  else
    printf '\n  %bSTATUS: INSTALLED — SOME SERVICES NEED ATTENTION%b\n' "$YELLOW" "$NC"
    printf '  Run Pterodactyl AutoFix / Status to inspect the inactive service(s).\n'
  fi
  printf '  Credentials are shown only on this terminal; save them securely.\n'
}
install_upstream(){
  local action="$1" tmp settings_file input_file='' domain admin_user admin_pass first_name last_name email
  local domain_mode='direct' server_ip='' resolved_ip='' letsencrypt_setting='false' rc=0
  tmp="$(mktemp /tmp/hero-cloud-upstream.XXXXXX.sh)" || return 1
  settings_file="$(mktemp /tmp/hero-cloud-install-settings.XXXXXX)" || { rm -f -- "$tmp"; return 1; }
  chmod 0600 "$settings_file"
  trap 'rm -f -- "${tmp:-}" "${settings_file:-}" "${input_file:-}"' RETURN
  turbo_prefetch "$([[ "$action" == 1 ]] && echo wings || echo panel)"

  if [[ "$action" == "0" || "$action" == "2" ]]; then
    big_panel_header 'PTERODACTYL' 'PANEL INSTALLER • GUIDED AUTOMATIC SETUP'
    printf '%b  ✦ ADMIN & DOMAIN CONFIGURATION ✦%b\n\n' "$LILAC" "$NC"
    printf '  %bDOMAIN CONNECTION MODE%b\n' "$LILAC" "$NC"
    printf '  [1] Direct DNS / VPS IP\n'
    printf '  [2] Cloudflare Tunnel (no VPS A-record required)\n\n'
    read -r -p 'Select mode [1/2]: ' domain_mode
    case "$domain_mode" in
      1) domain_mode='direct' ;;
      2) domain_mode='tunnel' ;;
      *) echo 'Invalid mode. Choose 1 or 2.'; return 1 ;;
    esac
    read -r -p 'Panel domain / public hostname (e.g. panel.example.com): ' domain
    domain="${domain,,}"
    [[ "$domain" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,}$ ]] || { echo 'Enter a valid public hostname.'; return 1; }

    if [[ "$domain_mode" == 'direct' ]]; then
      letsencrypt_setting='true'
      read -r -p 'Is this your own domain/DNS zone that you control? [Y/N]: ' owns_dns
      [[ "$owns_dns" =~ ^[Yy]$ ]] || { echo 'Please use a domain/DNS zone that you own or are authorized to manage.'; return 1; }
      server_ip="$(curl -4fsS --max-time 10 https://api.ipify.org || true)"
      [[ "$server_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo 'Could not detect public IPv4.'; return 1; }
      resolved_ip="$(getent ahostsv4 "$domain" 2>/dev/null | awk 'NR==1 {print $1}')"
      [[ -n "$resolved_ip" && "$resolved_ip" == "$server_ip" ]] || {
        echo "DNS for $domain must resolve to this VPS ($server_ip), or choose Cloudflare Tunnel mode."
        return 1
      }
    else
      echo
      read -r -p 'Is this your own Cloudflare DNS domain AND Tunnel? [Y/N]: ' owns_tunnel
      [[ "$owns_tunnel" =~ ^[Yy]$ ]] || { echo 'Please use a Cloudflare domain and Tunnel that you own or are authorized to manage.'; return 1; }
      echo 'Cloudflare Tunnel must already be installed and connected on this VPS.'
      echo 'Create its Public Hostname route before continuing:'
      echo "  Hostname: $domain"
      echo '  Service:  http://localhost:80'
      echo 'No Tunnel token will be requested or stored by this installer.'
      echo 'The hostname does not need to resolve directly to this VPS IP.'
      if ! systemctl is-active --quiet cloudflared; then
        echo 'Cloudflare Tunnel is not active on this VPS.'
        echo 'Connect your existing Tunnel first, then run the panel installation again.'
        return 1
      fi
    fi

    big_panel_header 'ADMIN ACCOUNT DETAILS' 'SECURE FIRST-ADMIN SETUP'
    read -r -p 'Admin username [admin]: ' admin_user
    admin_user="${admin_user:-admin}"
    [[ "$admin_user" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{1,189}[A-Za-z0-9]$ ]] || { echo 'Admin username must be 3-191 characters and use letters, numbers, dots, dashes or underscores.'; return 1; }
    read -r -s -p 'Admin password (minimum 10 characters): ' admin_pass; echo
    [[ ${#admin_pass} -ge 10 ]] || { echo 'Use a strong admin password with at least 10 characters; a weak default password is not allowed.'; return 1; }
    read -r -p 'Admin first name [Admin]: ' first_name
    first_name="${first_name:-Admin}"
    [[ -n "$first_name" ]] || { echo 'First name cannot be empty.'; return 1; }
    read -r -p 'Admin last name [User]: ' last_name
    last_name="${last_name:-User}"
    [[ -n "$last_name" ]] || { echo 'Last name cannot be empty.'; return 1; }
    read -r -p "Admin email [admin@$domain]: " email
    email="${email:-admin@$domain}"
    [[ "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] || { echo 'Invalid email address.'; return 1; }
  fi

  turbo_prefetch_wait
  repair_redis_repo_key || return 1
  apt-get update -y || return 1
  apt-get install -y curl ca-certificates python3 gnupg || return 1
  download_upstream_installer "$tmp" || return 1

  # Replace the upstream 0-7 chooser itself, not merely its input prompt.
  # The official script then runs the selected stable workflow directly.
  if ! python3 - "$tmp" "$action" <<'PY_PATCH'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
action = sys.argv[2]
text = p.read_text()
# The upstream wrapper must expose execute() and the recognizable interactive chooser.
if not re.search(r'(?m)^execute\(\)\s*\{', text):
    raise SystemExit('Upstream execute() function not found; refusing to patch an unknown installer.')
start_match = re.search(r'(?m)^welcome ""\s*$', text)
if not start_match:
    raise SystemExit('Upstream welcome/menu entry point not found; refusing an unattended run.')
end_match = re.search(r'(?m)^# Remove lib\.sh\b', text[start_match.end():])
if not end_match:
    raise SystemExit('Upstream menu end marker not found; refusing an unattended run.')
end = start_match.end() + end_match.start()
menu = text[start_match.start():end]
required = ('done=false', 'options=(', 'actions=(', 'What would you like to do?', 'Input 0-')
if not all(token in menu for token in required):
    raise SystemExit('The downloaded upstream menu layout is not recognized; refusing to patch it.')
if action == '0':
    replacement = 'welcome "panel"\nexecute "panel"\n'
elif action == '1':
    replacement = 'welcome "wings"\nexecute "wings"\n'
else:
    raise SystemExit('Unsupported guided component. Only panel or wings is allowed.')
text = text[:start_match.start()] + replacement + text[end:]
if re.search(r'What would you like to do\?|Input 0-', text):
    raise SystemExit('An upstream numeric chooser remains after patching.')
p.write_text(text)
PY_PATCH
  then
    echo 'ERROR: Could not safely remove the upstream 0-7 menu. Installation stopped.'
    return 1
  fi
  bash -n "$tmp" || { echo 'Patched upstream installer failed syntax validation.'; return 1; }

  if [[ "$action" == '0' ]]; then
    # INSTALL_SETTINGS is required by upstream v1.4.0 and is validated by its UI.
    # Keep settings root-owned/private; credentials are supplied through stdin only.
    cat > "$settings_file" <<EOF_SETTINGS
CONFIGURE_FIREWALL=false
CONFIGURE_LETSENCRYPT=$letsencrypt_setting
ASSUME_SSL=false
FQDN=$domain
EMAIL=$email
PANEL_MAJOR_VERSION=1
EOF_SETTINGS
    chmod 0600 "$settings_file"
    export INSTALL_SETTINGS="$settings_file"
    export PANEL_MAJOR_VERSION=1

    info 'Configuration complete. Press Y once to start the automated installation.'
    read -r -p 'Start installation? [Y/N]: ' confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { unset admin_pass INSTALL_SETTINGS; ok 'Installation cancelled.'; return 0; }

    loading_animation 'Preparing secure Pterodactyl installation'
    local install_log='/var/log/hero-cloud-pterodactyl-install.log'
    input_file="$(mktemp /tmp/hero-cloud-ptero-input.XXXXXX)" || { unset admin_pass INSTALL_SETTINGS; return 1; }
    chmod 0600 "$input_file"
    if [[ "$domain_mode" == 'tunnel' ]]; then
      # Blank DB fields select safe upstream defaults; all remaining answers are
      # aligned to the current upstream panel.sh prompt order.
      printf '%s\n' '' '' '' 'Asia/Kolkata' "$email" "$email" "$admin_user" "$first_name" "$last_name" "$admin_pass" "$domain" n n n n y > "$input_file"
      run_install_animation "$install_log" 'Installing Pterodactyl Panel' bash -c 'exec bash "$1" < "$2"' _ "$tmp" "$input_file" || rc=$?
    else
      # Direct DNS is verified first; request Let's Encrypt and keep UFW unchanged.
      printf '%s\n' '' '' '' 'Asia/Kolkata' "$email" "$email" "$admin_user" "$first_name" "$last_name" "$admin_pass" "$domain" n y n y > "$input_file"
      run_install_animation "$install_log" 'Installing Pterodactyl Panel + HTTPS' bash -c 'exec bash "$1" < "$2"' _ "$tmp" "$input_file" || rc=$?
    fi
    rm -f -- "$input_file"
    input_file=''
    unset INSTALL_SETTINGS
    if (( rc != 0 )); then
      unset admin_pass
      echo "Pterodactyl installer failed with exit code $rc. Starting safe automatic diagnostics/repair."
      if [[ -f /var/www/pterodactyl/artisan ]]; then pterodactyl_repair || true; fi
      echo "Installer log: /var/log/pterodactyl-installer.log"
      echo "Hero Cloud log: $AUTOFIX_LOG"
      return "$rc"
    fi

    activate_pterodactyl_services "$domain_mode" || echo 'Some services could not be activated automatically; see the service status below.'
    if [[ "$domain_mode" == 'tunnel' ]]; then
      if ! systemctl is-active --quiet cloudflared; then
        echo 'Panel install completed, but Cloudflare Tunnel is not active. Check cloudflared before using the URL.'
      fi
      echo 'Cloudflare Public Hostname route should point to http://localhost:80.'
      show_pterodactyl_install_summary "$domain" "$email" "$admin_pass" "https://$domain" "$domain_mode"
    else
      show_pterodactyl_install_summary "$domain" "$email" "$admin_pass" "https://$domain" "$domain_mode"
    fi
    unset admin_pass
  else
    local wings_log='/var/log/hero-cloud-wings-install.log'
    run_install_animation "$wings_log" 'Installing Pterodactyl Wings' bash "$tmp" || return $?
    if [[ -s /etc/pterodactyl/config.yml ]]; then
      printf '\n%b$ systemctl enable --now wings%b\n' "$CYAN" "$NC"
      systemctl enable --now wings || return 1
      systemctl --no-pager --full status wings 2>/dev/null | sed -n '1,18p' || true
    else
      echo 'Wings installer finished, but /etc/pterodactyl/config.yml is missing. Complete Node configuration before starting Wings.'
    fi
  fi
}


node_setup(){
  local panel_url node_id config_path
  echo
  read -r -p 'Panel URL (e.g. https://panel.example.com): ' panel_url
  [[ "$panel_url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/?$ ]] || {
    echo 'Use a valid HTTPS panel URL.'; read -r -p 'Press Enter...' _; return 0;
  }
  read -r -p 'Node ID (shown in Panel Admin > Nodes): ' node_id
  [[ "$node_id" =~ ^[0-9]+$ ]] || {
    echo 'Node ID must be numeric.'; read -r -p 'Press Enter...' _; return 0;
  }
  echo
  echo 'Create the Node in your Panel first, then use Configuration > Generate Token/Configuration.'
  echo 'Save the generated Wings config.yml on this server. It contains private credentials; do not share it.'
  read -r -p 'Full path to generated config.yml: ' config_path
  [[ -f "$config_path" && -r "$config_path" ]] || {
    echo 'Cannot read that config file.'; read -r -p 'Press Enter...' _; return 0;
  }
  grep -Eq '^[[:space:]]*token_id:' "$config_path" &&
  grep -Eq '^[[:space:]]*token:' "$config_path" &&
  grep -Eq '^[[:space:]]*remote:' "$config_path" || {
    echo 'This does not look like a generated Wings config.yml (token_id/token/remote missing).'
    read -r -p 'Press Enter...' _; return 0;
  }
  echo
  echo "Panel: $panel_url"
  echo "Node ID: $node_id"
  echo "Config: $config_path"
  echo 'The generated config includes the actual node credentials.'
  read -r -p 'Install Wings and apply this Node configuration? [Y/N]: ' confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { echo 'Cancelled.'; return 0; }

  install_upstream 1
  apt-get install -y ca-certificates curl
  install -d -m 0755 /etc/pterodactyl
  install -m 0600 "$config_path" /etc/pterodactyl/config.yml
  systemctl enable wings >/dev/null 2>&1 || true
  if systemctl restart wings; then
    sleep 2
    if systemctl is-active --quiet wings; then
      ok "Wings service is running for Node ID $node_id."
      echo "Check the node in Panel: $panel_url"
    else
      echo 'Wings service did not become active. Recent logs:'
      journalctl -u wings -n 35 --no-pager || true
    fi
  else
    echo 'Could not restart Wings. Check the service logs:'
    journalctl -u wings -n 35 --no-pager || true
  fi
  read -r -p 'Press Enter to return...' _
}

wings_menu(){
  local w
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'WINGS & NODE CONTROL CENTER' 'PTERODACTYL WINGS INSTALLATION AND NODE CONFIGURATION'
    printf '  %b[01]  INSTALL PTERODACTYL WINGS%b\n\n' "$LILAC" "$NC"
    printf '  %b[02]  NODE SETUP — APPLY GENERATED NODE CONFIG%b\n\n' "$LILAC" "$NC"
    printf '  %b[00]  BACK TO HOME%b\n\n' "$WHITE" "$NC"
    read -r -p '  SELECT OPTION NUMBER: ' w
    case "$w" in
      1|01) run_with_autofix wings_install || true; read -r -p 'Press Enter to return...' _ ;;
      2|02) node_setup ;;
      0|00) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

# ───────────── THEMES (5): presets, custom colours, random ─────────────
HERO_THEME_MARK='<!-- hero-cloud-theme -->'
theme_preset(){ # sets T_NAME T_BG T_PR T_FG
  case "$1" in
    1)  T_NAME='Obsidian Cyan';  T_BG='#0f172a'; T_PR='#22d3ee'; T_FG='#e5e7eb' ;;
    2)  T_NAME='Ocean Blue';     T_BG='#0b1b33'; T_PR='#38bdf8'; T_FG='#e0f2fe' ;;
    3)  T_NAME='Forest Green';   T_BG='#10251b'; T_PR='#34d399'; T_FG='#ecfdf5' ;;
    4)  T_NAME='Crimson Red';    T_BG='#2a1018'; T_PR='#fb7185'; T_FG='#fff1f2' ;;
    5)  T_NAME='Royal Purple';   T_BG='#21143a'; T_PR='#c084fc'; T_FG='#f3e8ff' ;;
    6)  T_NAME='Sunset Orange';  T_BG='#2b1608'; T_PR='#fb923c'; T_FG='#fff7ed' ;;
    7)  T_NAME='Neon Pink';      T_BG='#1a0b1f'; T_PR='#f472b6'; T_FG='#fdf2f8' ;;
    8)  T_NAME='Matrix Hacker';  T_BG='#020b05'; T_PR='#22c55e'; T_FG='#bbf7d0' ;;
    9)  T_NAME='Gold Black';     T_BG='#0a0a0a'; T_PR='#facc15'; T_FG='#fefce8' ;;
    10) T_NAME='Arctic Light';   T_BG='#f1f5f9'; T_PR='#0284c7'; T_FG='#0f172a' ;;
    11) T_NAME='Hero Cloud';     T_BG='#120a24'; T_PR='#e879f9'; T_FG='#f5f3ff' ;;
    *) return 1 ;;
  esac
}
theme_inject_css(){
  local panel="$1" bg="$2" primary="$3" fg="$4" css="$1/public/themes/hero-cloud.css" tpl="$1/resources/views/templates/wrapper.blade.php" ver
  ver="$(date +%s)"
  install -d -m 0755 "$panel/public/themes"
  cat > "$css" <<CSS
/* Hero Cloud theme */
html, body { background: $bg !important; color: $fg !important; }
body { background: linear-gradient(135deg, $bg 0%, color-mix(in srgb, $bg 78%, $primary) 100%) fixed !important; }
#app { background: transparent !important; color: $fg !important; }
a { color: $primary !important; }
button[type=submit], button[class*="primary"] { background-color: $primary !important; color: $bg !important; border-color: $primary !important; }
input, select, textarea { background-color: color-mix(in srgb, $bg 82%, $fg) !important; color: $fg !important; border-color: color-mix(in srgb, $bg 60%, $primary) !important; }
input:focus, select:focus, textarea:focus { border-color: $primary !important; box-shadow: 0 0 0 2px color-mix(in srgb, $primary 35%, transparent) !important; }
::selection { background: $primary; color: $bg; }
::-webkit-scrollbar { width: 10px; height: 10px; } ::-webkit-scrollbar-thumb { background: $primary; border-radius: 6px; } ::-webkit-scrollbar-track { background: $bg; }
CSS
  chmod 0644 "$css"
  [[ -f "$tpl" ]] || { echo 'Panel template not found; cannot inject theme.'; return 1; }
  if grep -qF "$HERO_THEME_MARK" "$tpl"; then
    sed -i "s#hero-cloud.css?v=[0-9]*#hero-cloud.css?v=$ver#" "$tpl"
  else
    sed -i "0,/<\/head>/s##    $HERO_THEME_MARK<link rel=\"stylesheet\" href=\"/themes/hero-cloud.css?v=$ver\">\n    </head>#" "$tpl"
  fi
  grep -qF "$HERO_THEME_MARK" "$tpl" || { echo 'Could not add the stylesheet link to the panel template.'; return 1; }
  (cd "$panel" && php artisan view:clear >/dev/null 2>&1) || true
}
theme_reset_css(){
  local panel="$1" tpl="$1/resources/views/templates/wrapper.blade.php"
  rm -f "$panel/public/themes/hero-cloud.css"
  [[ -f "$tpl" ]] && sed -i "/hero-cloud-theme/d" "$tpl"
  (cd "$panel" && php artisan view:clear >/dev/null 2>&1) || true
}
theme_apply(){
  local panel="$1" name="$2" bg="$3" pr="$4" fg="$5" native="$6" id
  id="hero-$(printf '%s' "$name" | tr '[:upper:] ' '[:lower:]-' | tr -cd 'a-z0-9-')"
  if (( native )); then
    theme_create "$panel" "$id" "$bg" "$pr" "$fg"
    (cd "$panel" && php artisan p:theme:apply "$id") && ok "✓ Theme applied: $name" || echo 'Theme apply failed.'
  else
    theme_inject_css "$panel" "$bg" "$pr" "$fg" && ok "✓ Theme applied: $name — hard-refresh the browser (Ctrl+F5)." || echo 'Theme injection failed.'
  fi
}
theme_menu(){
  local panel_dir='/var/www/pterodactyl' native=0 t n hx_bg hx_pr hx_fg
  local T_NAME T_BG T_PR T_FG
  if [[ ! -f "$panel_dir/artisan" ]]; then
    echo; echo 'Pterodactyl Panel was not found. Install it first from [2] Panel → Pterodactyl.'; pause; return 0
  fi
  (cd "$panel_dir" && php artisan list --raw 2>/dev/null | grep -q '^p:theme:apply$') && native=1
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'THEME COLOR STUDIO' "MODE: $([[ $native == 1 ]] && echo 'NATIVE (PANEL 2.0+)' || echo 'CSS INJECTION (PANEL 1.x)')"
    printf '  [1]  Obsidian Cyan      [6]  Sunset Orange\n  [2]  Ocean Blue         [7]  Neon Pink\n  [3]  Forest Green       [8]  Matrix Hacker\n  [4]  Crimson Red        [9]  Gold Black\n  [5]  Royal Purple       [10] Arctic Light\n  [11] Hero Cloud (signature)\n\n  [12] CUSTOM colours (your own HEX)\n  [13] RANDOM theme\n  [14] Reset to default\n  [0]  Back\n\n'
    read -r -p '  Select Theme: ' t || return 0
    case "$t" in
      [1-9]|1[01]) theme_preset "$t"; theme_apply "$panel_dir" "$T_NAME" "$T_BG" "$T_PR" "$T_FG" "$native" ;;
      12)
        echo '  Enter HEX colours like #1e1b4b'
        read -r -p '  Background: ' hx_bg || continue; read -r -p '  Accent / buttons: ' hx_pr || continue; read -r -p '  Text: ' hx_fg || continue
        if [[ "$hx_bg" =~ ^#[0-9a-fA-F]{6}$ && "$hx_pr" =~ ^#[0-9a-fA-F]{6}$ && "$hx_fg" =~ ^#[0-9a-fA-F]{6}$ ]]; then
          theme_apply "$panel_dir" 'custom' "$hx_bg" "$hx_pr" "$hx_fg" "$native"
        else echo '  Invalid HEX (use 6 digits, e.g. #22d3ee).'; fi ;;
      13) n=$(( (RANDOM % 11) + 1 )); theme_preset "$n"; echo "  Random pick: $T_NAME"; theme_apply "$panel_dir" "$T_NAME" "$T_BG" "$T_PR" "$T_FG" "$native" ;;
      14) if (( native )); then (cd "$panel_dir" && php artisan p:theme:reset) || true; fi
          theme_reset_css "$panel_dir"; ok '✓ Theme reset to default.' ;;
      0) return 0 ;;
      *) echo 'Invalid option.'; sleep 1; continue ;;
    esac
    pause
  done
}

theme_create(){
  local root="$1" id="$2" bg="$3" primary="$4" fg="$5" dir
  dir="$root/themes/$id"
  install -d -m 0755 "$dir"
  cat > "$dir/theme.json" <<EOF
{
  "id": "$id",
  "name": "$id",
  "version": "1.0.0"
}
EOF
  cat > "$dir/tokens.css" <<EOF
.dark {
  --background: $bg;
  --card: color-mix(in srgb, $bg 88%, white);
  --primary: $primary;
  --accent: $primary;
  --foreground: $fg;
  --card-foreground: $fg;
  --radius: 0.65rem;
}
EOF
}

# ───────────── CLOUDFLARE: tunnel token + DNS (paste token → connected) ─────────────
CF_ENV='/etc/cloudflared/tunnel.env'
CF_TOKEN_FILE='/etc/cloudflared/tunnel-token'

# Accepts a bare token OR a pasted command such as "sudo cloudflared service install eyJ..."
cf_extract_token(){ printf '%s' "$1" | grep -oE 'eyJ[A-Za-z0-9_+/=-]{40,}' | tail -n1 || true; }
cf_token_valid(){
  local t="$1" b
  b="$(printf '%s' "$t" | tr '_-' '/+')"
  while (( ${#b} % 4 != 0 )); do b+='='; done
  printf '%s' "$b" | base64 -d 2>/dev/null | jq -e '.a and .t and .s' >/dev/null 2>&1
}
cf_install_binary(){
  local deb
  command -v cloudflared >/dev/null 2>&1 && return 0
  info 'Installing Cloudflare Tunnel client (cloudflared)...'
  wait_for_apt || true
  apt-get update -y >>"$AUTOFIX_LOG" 2>&1 || true
  pkg_install curl ca-certificates gnupg jq >>"$AUTOFIX_LOG" 2>&1 || { quiet_autofix; pkg_install curl ca-certificates gnupg jq >>"$AUTOFIX_LOG" 2>&1 || true; }
  # Method 1: official Cloudflare apt repository
  install -d -m 0755 /usr/share/keyrings
  if curl -fsSL --retry 3 https://pkg.cloudflare.com/cloudflare-main.gpg -o /usr/share/keyrings/cloudflare-main.gpg 2>>"$AUTOFIX_LOG"; then
    printf 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main\n' > /etc/apt/sources.list.d/cloudflared.list
    apt-get update -y >>"$AUTOFIX_LOG" 2>&1 || true
    pkg_install cloudflared >>"$AUTOFIX_LOG" 2>&1 && command -v cloudflared >/dev/null 2>&1 && { ok '✓ cloudflared installed (apt repository).'; return 0; }
  fi
  # Method 2: official .deb from GitHub releases
  echo 'Apt repository unavailable; trying the official release package...'
  rm -f /etc/apt/sources.list.d/cloudflared.list
  deb="$(mktemp --suffix=.deb)"
  if curl -fsSL --retry 3 https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64.deb -o "$deb" 2>>"$AUTOFIX_LOG" && dpkg -i "$deb" >>"$AUTOFIX_LOG" 2>&1; then
    rm -f "$deb"; ok '✓ cloudflared installed (release .deb).'; return 0
  fi
  # Method 3: plain binary
  echo 'Package install failed; trying the plain binary...'
  if curl -fsSL --retry 3 https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 -o /usr/local/bin/cloudflared 2>>"$AUTOFIX_LOG"; then
    chmod 0755 /usr/local/bin/cloudflared; rm -f "$deb"; ok '✓ cloudflared installed (binary).'; return 0
  fi
  rm -f "$deb"
  echo 'Could not download cloudflared. Check that this VPS can reach pkg.cloudflare.com and github.com.'
  return 1
}
cf_write_service(){
  local proto="${1:-auto}" bin flag=''
  bin="$(command -v cloudflared)" || return 1
  [[ "$proto" == auto ]] || flag="--protocol $proto"
  cat > /etc/systemd/system/cloudflared.service <<UNIT
[Unit]
Description=Cloudflare Tunnel (Hero Cloud)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
EnvironmentFile=$CF_ENV
ExecStart=$bin tunnel --no-autoupdate $flag run
Restart=always
RestartSec=5s
TimeoutStartSec=0

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
}
cf_connected(){ journalctl -u cloudflared --since '-2min' --no-pager 2>/dev/null | grep -qiE 'Registered tunnel connection|Connection [0-9a-f-]+ registered'; }
cf_wait_connected(){
  local i
  for ((i=1;i<=25;i++)); do
    systemctl is-active --quiet cloudflared || return 1
    cf_connected && return 0
    printf '\r  %bWaiting for Cloudflare to confirm the tunnel... %ss%b' "$DIM" "$i" "$NC"; sleep 1
  done
  echo; return 1
}
install_cloudflared_token(){
  local token="$1" attempt proto
  [[ -n "$token" ]] || { echo 'Cloudflare Tunnel token is empty.'; return 1; }
  cf_install_binary || return 1
  install -d -m 0700 /etc/cloudflared
  ( umask 077; printf 'TUNNEL_TOKEN=%s\n' "$token" > "$CF_ENV"; printf '%s' "$token" > "$CF_TOKEN_FILE" )
  chmod 0600 "$CF_ENV" "$CF_TOKEN_FILE"
  systemctl stop cloudflared >/dev/null 2>&1 || true
  # Auto-fix ladder: default protocol first, then HTTP/2 (works when UDP/QUIC is blocked).
  for proto in auto http2; do
    cf_write_service "$proto" || return 1
    systemctl enable cloudflared >/dev/null 2>&1 || true
    systemctl restart cloudflared || true
    if cf_wait_connected; then
      echo; ok "✓ Cloudflare Tunnel CONNECTED (protocol: $proto). Token stored root-only."
      echo '  Set the public hostname → service (e.g. http://localhost:80) in Cloudflare Zero Trust → Networks → Tunnels.'
      return 0
    fi
    [[ "$proto" == auto ]] && printf '\n%bNot connected yet — AutoFix is switching the tunnel to HTTP/2 and retrying...%b\n' "$YELLOW" "$NC"
  done
  echo; echo 'Tunnel service started but Cloudflare did not confirm a connection. Last log lines:'
  journalctl -u cloudflared -n 20 --no-pager 2>/dev/null | sed 's/^/  /' || true
  echo '  Check: token is a TUNNEL token (starts with eyJ), and outbound port 7844 is not blocked by a firewall.'
  return 1
}
cloudflare_tunnel_connect(){
  local raw token
  echo
  if [[ -s "$CF_TOKEN_FILE" ]] && systemctl is-active --quiet cloudflared 2>/dev/null; then
    echo '  A tunnel is already running on this VPS.'
    confirm_yes 'Replace it with a new token?' || { echo '  Kept the existing tunnel.'; return 0; }
  fi
  echo '  Paste your Cloudflare TUNNEL token (or the whole "cloudflared ... install eyJ..." command).'
  read -r -s -p '  TOKEN (hidden): ' raw || return 1
  echo
  [[ -n "$raw" ]] || { echo '  Nothing was pasted.'; return 1; }
  token="$(cf_extract_token "$raw")"
  if [[ -z "$token" ]]; then
    echo '  This does not look like a Tunnel token (it should start with "eyJ").'
    echo '  If this is an API token, use option [01] CLOUDFLARE DNS API TOKEN instead.'
    return 1
  fi
  printf '  Token received (%s characters).\n' "${#token}"
  command -v jq >/dev/null 2>&1 || pkg_install jq >>"$AUTOFIX_LOG" 2>&1 || true
  if command -v jq >/dev/null 2>&1 && ! cf_token_valid "$token"; then
    echo '  Warning: the token could not be decoded (may be cut off while pasting).'
    confirm_yes 'Try to connect anyway?' || return 1
  fi
  install_cloudflared_token "$token"
}
cloudflare_tunnel_manage(){
  local t
  printf '  [1] Status & recent logs  [2] Restart tunnel  [3] Stop tunnel  [4] Remove tunnel  [0] Back\n'
  read -r -p '  Select: ' t || return 0
  case "$t" in
    1) systemctl --no-pager status cloudflared 2>/dev/null | sed -n '1,12p' || echo 'Tunnel service not installed.'
       echo; journalctl -u cloudflared -n 15 --no-pager 2>/dev/null | sed 's/^/  /' || true
       cf_connected && ok '  ✓ Cloudflare reports the tunnel as connected.' || echo '  No recent "registered" message in the logs.' ;;
    2) systemctl restart cloudflared && cf_wait_connected && ok '  ✓ Connected.' || echo '  Restarted, but not confirmed connected yet.' ;;
    3) systemctl stop cloudflared && echo '  Tunnel stopped.' ;;
    4) confirm_yes 'Remove the tunnel service and stored token?' || return 0
       systemctl disable --now cloudflared 2>/dev/null || true
       rm -f /etc/systemd/system/cloudflared.service "$CF_ENV" "$CF_TOKEN_FILE"; systemctl daemon-reload
       ok '  Tunnel service and token removed (cloudflared program kept).' ;;
  esac
}

# DNS: API token → pick zone → create/update an A record (root or subdomain)
cloudflare_dns_connect(){
  local server_ip token zr zc i pick zone_domain zone_id sub fqdn proxied recs rid payload result
  command -v jq >/dev/null 2>&1 || pkg_install jq curl ca-certificates >>"$AUTOFIX_LOG" 2>&1 || { echo 'jq is required and could not be installed.'; return 1; }
  echo
  read -r -s -p '  Cloudflare API Token (hidden): ' token || return 1; echo
  token="$(printf '%s' "$token" | tr -d '[:space:]"'"'")"
  [[ -n "$token" ]] || { echo '  API token cannot be empty.'; return 1; }
  [[ "$token" == eyJ* ]] && { echo '  That is a TUNNEL token. Use option [02] for it.'; return 1; }
  server_ip="$(curl -4fsS --max-time 10 https://api.ipify.org 2>/dev/null || true)"
  [[ "$server_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo '  Could not detect this server IPv4. Check internet access.'; return 1; }
  info "Detected server IPv4: $server_ip"
  zr="$(curl -sS --get 'https://api.cloudflare.com/client/v4/zones' -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data-urlencode 'status=active' --data-urlencode 'per_page=50' 2>&1)" || { echo '  Cloudflare API request failed (network).'; return 1; }
  if [[ "$(jq -r '.success' <<<"$zr" 2>/dev/null)" != true ]]; then
    echo "  Cloudflare rejected the token: $(jq -r '[.errors[]?.message] | join(", ")' <<<"$zr" 2>/dev/null)"
    echo '  Create a token with: Zone → Zone → Read, and Zone → DNS → Edit.'; return 1
  fi
  zc="$(jq '.result | length' <<<"$zr")"
  (( zc > 0 )) || { echo '  No active zones are accessible to this token (needs Zone:Read + DNS:Edit).'; return 1; }
  pick=1
  if (( zc > 1 )); then
    echo '  Zones available:'
    for ((i=0;i<zc;i++)); do printf '   [%s] %s\n' "$((i+1))" "$(jq -r ".result[$i].name" <<<"$zr")"; done
    read -r -p '  Choose zone number: ' pick || return 1
    [[ "$pick" =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= zc )) || { echo '  Invalid choice.'; return 1; }
  fi
  zone_domain="$(jq -r ".result[$((pick-1))].name" <<<"$zr")"; zone_id="$(jq -r ".result[$((pick-1))].id" <<<"$zr")"
  info "Zone: $zone_domain"
  read -r -p '  Subdomain (e.g. panel — blank for root domain): ' sub || return 1
  if [[ -z "$sub" ]]; then fqdn="$zone_domain"
  elif [[ "$sub" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$ ]]; then fqdn="${sub}.${zone_domain}"
  else echo '  Invalid subdomain.'; return 1; fi
  proxied=false
  confirm_yes "Enable Cloudflare proxy (orange cloud) for $fqdn? (No = DNS only, needed for Wings/Minecraft)" && proxied=true
  confirm_yes "Create/update A record $fqdn → $server_ip ?" || { ok '  Cancelled; nothing changed.'; return 0; }
  recs="$(curl -sS --get "https://api.cloudflare.com/client/v4/zones/$zone_id/dns_records" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data-urlencode 'type=A' --data-urlencode "name=$fqdn")" || { echo '  Could not read DNS records.'; return 1; }
  [[ "$(jq -r '.success' <<<"$recs")" == true ]] || { echo "  Cannot list records: $(jq -r '[.errors[]?.message] | join(", ")' <<<"$recs")"; return 1; }
  rid="$(jq -r --arg n "$fqdn" '.result[] | select(.name==$n) | .id' <<<"$recs" | head -n1)"
  payload="$(jq -n --arg n "$fqdn" --arg c "$server_ip" --argjson p "$proxied" '{type:"A",name:$n,content:$c,ttl:1,proxied:$p}')"
  if [[ -n "$rid" ]]; then
    result="$(curl -sS -X PUT "https://api.cloudflare.com/client/v4/zones/$zone_id/dns_records/$rid" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data "$payload")"
  else
    result="$(curl -sS -X POST "https://api.cloudflare.com/client/v4/zones/$zone_id/dns_records" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data "$payload")"
  fi
  if [[ "$(jq -r '.success' <<<"$result" 2>/dev/null)" == true ]]; then
    ok "✓ DNS connected: $fqdn → $server_ip (proxy: $proxied). Propagation can take a few minutes."
  else
    echo "  DNS operation failed: $(jq -r '[.errors[]?.message] | join(", ")' <<<"$result" 2>/dev/null)"; return 1
  fi
}

toolbox_menu(){
  local t
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'DNS & TOKEN CONNECTION CENTER' 'CLOUDFLARE DNS AND TUNNEL TOKEN SETUP'
    printf '  %b[01]  CLOUDFLARE DNS API TOKEN CONNECT%b\n        Verify token, pick zone, create the A record\n\n' "$LILAC" "$NC"
    printf '  %b[02]  CLOUDFLARE TUNNEL TOKEN CONNECT%b\n        Paste token → cloudflared installed and connected\n\n' "$LILAC" "$NC"
    printf '  %b[03]  TUNNEL STATUS / RESTART / REMOVE%b\n\n' "$LILAC" "$NC"
    printf '  %b[00]  BACK TO HOME%b\n\n' "$WHITE" "$NC"
    read -r -p '  SELECT OPTION NUMBER: ' t || return 0
    case "$t" in
      1|01) cloudflare_dns_connect || true; pause ;;
      2|02) cloudflare_tunnel_connect || true; pause ;;
      3|03) cloudflare_tunnel_manage || true; pause ;;
      0|00) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

# ───────────── AutoFix helpers: errors are repaired and the action is retried ─────────────
pause(){ read -r -p '  Press Enter to return...' _ || true; }
pkg_install(){ DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"; }
confirm_yes(){ local a; read -r -p "  $1 [Y/N]: " a || return 1; [[ "$a" =~ ^[Yy]$ ]]; }

# ───────────── TURBO ENGINE: fast installs + fast AutoFix ─────────────
TURBO_APT='/etc/apt/apt.conf.d/99hero-turbo'
TURBO_DPKG='/etc/dpkg/dpkg.cfg.d/99hero-turbo'
TURBO_DEPTH=0; TURBO_T0=0; TURBO_PF_PID=''
turbo_enabled(){ [[ "${HERO_TURBO:-1}" != 0 && ! -f /etc/hero-cloud/turbo.off ]]; }

turbo_on(){
  turbo_enabled || return 0
  TURBO_DEPTH=$((TURBO_DEPTH+1))
  (( TURBO_DEPTH > 1 )) && return 0
  TURBO_T0=$SECONDS
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1 APT_LISTCHANGES_FRONTEND=none UCF_FORCE_CONFFOLD=1
  export COMPOSER_ALLOW_SUPERUSER=1 COMPOSER_NO_INTERACTION=1 COMPOSER_PROCESS_TIMEOUT=0 COMPOSER_MEMORY_LIMIT=-1 COMPOSER_DISABLE_XDEBUG_WARN=1
  export npm_config_audit=false npm_config_fund=false npm_config_update_notifier=false
  {
    printf 'Acquire::Languages "none";\nAcquire::Retries "3";\nAcquire::http::Timeout "20";\nAcquire::https::Timeout "20";\n'
    printf 'DPkg::Lock::Timeout "120";\nDpkg::Use-Pty "0";\nAPT::Color "0";\n'
    printf 'Dpkg::Options { "--force-confdef"; "--force-confold"; };\n'
    # IPv6 stalls are the #1 cause of slow apt on VPSes; only force IPv4 when the host has an IPv4 route.
    [[ -n "$(ip -4 route show default 2>/dev/null)" ]] && printf 'Acquire::ForceIPv4 "true";\n'
  } > "$TURBO_APT" 2>/dev/null || true
  printf 'force-unsafe-io\n' > "$TURBO_DPKG" 2>/dev/null || true   # skip fsync while installing (removed afterwards)
  # Background updaters would otherwise hold the apt lock.
  systemctl stop apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service unattended-upgrades.service >/dev/null 2>&1 || true
  trap 'turbo_off' EXIT
  trap 'exit 130' INT TERM
}
turbo_off(){
  (( TURBO_DEPTH > 0 )) || return 0
  TURBO_DEPTH=$((TURBO_DEPTH-1))
  (( TURBO_DEPTH > 0 )) && return 0
  local e=$((SECONDS-TURBO_T0))
  rm -f "$TURBO_APT" "$TURBO_DPKG"
  systemctl start apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1 || true
  sync
  trap - EXIT INT TERM
  printf '\n%b⚡ TURBO finished in %dm %02ds%b\n' "$YELLOW" $((e/60)) $((e%60)) "$NC"
}
turbo_toggle(){
  install -d -m 0755 /etc/hero-cloud
  if [[ -f /etc/hero-cloud/turbo.off ]]; then rm -f /etc/hero-cloud/turbo.off; ok '⚡ Turbo mode: ON'; else : > /etc/hero-cloud/turbo.off; echo 'Turbo mode: OFF (installs use plain apt settings).'; fi
}
# Pre-download panel packages in the background while the user is still typing the setup form.
turbo_prefetch(){
  local kind="${1:-panel}" pkgs
  turbo_enabled || return 0
  [[ -z "$TURBO_PF_PID" ]] || return 0
  case "$kind" in
    panel) pkgs='nginx mariadb-server redis-server curl tar unzip git ca-certificates gnupg lsb-release certbot python3-certbot-nginx cron software-properties-common' ;;
    *)     pkgs='curl ca-certificates tar gnupg' ;;
  esac
  ( wait_for_apt || true; apt-get update -y -qq && apt-get install -y -qq --download-only $pkgs ) >>"$AUTOFIX_LOG" 2>&1 &
  TURBO_PF_PID=$!
  printf '%b⚡ Turbo: packages are pre-downloading in the background while you fill in the form.%b\n' "$YELLOW" "$NC"
}
turbo_prefetch_wait(){
  [[ -n "$TURBO_PF_PID" ]] || return 0
  printf '%b⚡ Turbo: finishing the background download...%b\n' "$DIM" "$NC"
  wait "$TURBO_PF_PID" 2>/dev/null || true
  TURBO_PF_PID=''
}

# ───────────── Fast AutoFix: targeted checks only, services restarted in parallel ─────────────
wait_for_apt(){
  local n=0
  while pgrep -x apt >/dev/null 2>&1 || pgrep -x apt-get >/dev/null 2>&1 || pgrep -x dpkg >/dev/null 2>&1 || pgrep -f unattended-upgr >/dev/null 2>&1; do
    n=$((n+1))
    (( n == 3 )) && systemctl stop unattended-upgrades apt-daily.service apt-daily-upgrade.service >/dev/null 2>&1 || true
    (( n > 90 )) && return 1
    sleep 1
  done
  return 0
}
needs_repair(){
  [[ -n "$(dpkg --audit 2>&1 || true)" ]] && return 0
  apt-get check >/dev/null 2>&1 || return 0
  grep -RqsE 'packages\.redis\.io' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null && return 0
  curl -4fsS --max-time 3 -o /dev/null https://deb.debian.org 2>/dev/null || curl -4fsS --max-time 3 -o /dev/null https://archive.ubuntu.com 2>/dev/null || return 0
  return 1
}
# quiet_autofix [broken=0|1] — fast path skips apt-get update unless something was actually broken.
quiet_autofix(){
  local broken="${1:-1}" svc used t0=$SECONDS; local -a pids=()
  log_fix 'Fast autofix started'
  if ! pgrep -x apt >/dev/null 2>&1 && ! pgrep -x apt-get >/dev/null 2>&1 && ! pgrep -x dpkg >/dev/null 2>&1; then
    rm -f /var/lib/dpkg/lock /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock /var/cache/apt/archives/lock
  fi
  if [[ -n "$(dpkg --audit 2>/dev/null || true)" ]]; then
    DEBIAN_FRONTEND=noninteractive dpkg --configure -a --force-confdef --force-confold >>"$AUTOFIX_LOG" 2>&1 || true
  fi
  apt-get check >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get -f install -y >>"$AUTOFIX_LOG" 2>&1 || true
  if grep -RqsE 'packages\.redis\.io' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null; then
    repair_redis_repo_key >>"$AUTOFIX_LOG" 2>&1 || true
  fi
  used="$(df -P / | awk 'NR==2 {gsub(/%/,"",$5); print $5}')"
  if [[ "$used" =~ ^[0-9]+$ ]] && (( used >= 95 )); then
    apt-get clean >>"$AUTOFIX_LOG" 2>&1 || true; journalctl --vacuum-size=100M >>"$AUTOFIX_LOG" 2>&1 || true
  fi
  if (( broken == 1 )); then
    apt-get update -y >>"$AUTOFIX_LOG" 2>&1 || true
    pkg_install curl ca-certificates git unzip tar >>"$AUTOFIX_LOG" 2>&1 || true
  fi
  for svc in nginx mariadb mysql redis-server docker cloudflared; do
    if systemctl list-unit-files "${svc}.service" --no-legend 2>/dev/null | grep -q "${svc}.service"; then
      ( systemctl is-active --quiet "$svc" || systemctl restart "$svc" >>"$AUTOFIX_LOG" 2>&1 || true ) &
      pids+=($!)
    fi
  done
  (( ${#pids[@]} > 0 )) && wait "${pids[@]}" 2>/dev/null || true
  systemctl reset-failed >/dev/null 2>&1 || true
  log_fix "Fast autofix finished in $((SECONDS-t0))s"
  printf '%b⚡ AutoFix finished in %ss%b\n' "$DIM" "$((SECONDS-t0))" "$NC"
}
# run_with_autofix <function>: turbo ON, run, on failure repair quickly and retry once if something was broken.
run_with_autofix(){
  local fn="$1" rc=0 broken=0
  turbo_on
  "$fn" || rc=$?
  if (( rc != 0 )); then
    printf '\n%b⚠ Error detected (exit %s) — fast AutoFix is checking the system...%b\n' "$YELLOW" "$rc" "$NC"
    needs_repair && broken=1
    quiet_autofix "$broken"
    if (( broken == 1 )); then
      printf '%b✓ Problems repaired. Retrying automatically...%b\n' "$GREEN" "$NC"
      rc=0; "$fn" || rc=$?
    else
      printf '%bNo system-level fault found; the error is specific to this action (see output above).%b\n' "$DIM" "$NC"
    fi
  fi
  turbo_off
  return "$rc"
}
wings_install(){ install_upstream 1; }

# safe_call <menu_function>: a failing menu can never crash the whole dashboard.
safe_call(){
  local rc=0
  ( "$1" ) || rc=$?
  (( rc != 0 )) && { log_fix "Menu $1 returned $rc"; printf '%bReturned with status %s (see %s).%b\n' "$DIM" "$rc" "$AUTOFIX_LOG" "$NC"; sleep 1; }
  return 0
}

# ───────────── SYSTEM (6) ─────────────
system_diagnostics(){
  big_panel_header 'DIAGNOSTICS' 'FULL HEALTH REPORT'
  printf '%bOS:%b %s\n' "$LILAC" "$NC" "$(. /etc/os-release; echo "${PRETTY_NAME:-unknown}")"
  printf '%bKernel:%b %s   %bArch:%b %s\n' "$LILAC" "$NC" "$(uname -r)" "$LILAC" "$NC" "$(uname -m)"
  printf '%bCPU:%b %s cores   %bLoad:%b %s\n' "$LILAC" "$NC" "$(nproc)" "$LILAC" "$NC" "$(cut -d' ' -f1-3 /proc/loadavg)"
  echo; free -h; echo; df -h / | sed -n '1,2p'
  echo; printf '%bFailed services:%b\n' "$LILAC" "$NC"; systemctl --failed --no-legend 2>/dev/null | sed 's/^/  /' || true
  echo; printf '%bListening ports:%b\n' "$LILAC" "$NC"; ss -tulpn 2>/dev/null | awk 'NR==1 || /LISTEN|UNCONN/' | head -25 || true
  if command -v docker >/dev/null 2>&1; then echo; printf '%bDocker:%b %s containers running\n' "$LILAC" "$NC" "$(docker ps -q 2>/dev/null | wc -l)"; fi
  echo; printf '%bPublic IPv4:%b %s\n' "$LILAC" "$NC" "$(curl -4fsS --max-time 4 https://api.ipify.org 2>/dev/null || echo unavailable)"
  pause
}
os_update(){
  wait_for_apt || true
  apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y && apt-get autoremove -y
}
services_manager(){
  local svc act list='nginx mariadb mysql redis-server pteroq wings docker cloudflared fail2ban ufw pufferpanel crafty mcsmanager-web mcsmanager-daemon'
  big_panel_header 'SERVICES MANAGER' 'START • STOP • RESTART • STATUS'
  for svc in $list; do
    if systemctl list-unit-files "${svc}.service" --no-legend 2>/dev/null | grep -q "${svc}.service"; then
      if systemctl is-active --quiet "$svc"; then printf '  %b●%b %s\n' "$GREEN" "$NC" "$svc"; else printf '  %b●%b %s\n' "$RED" "$NC" "$svc"; fi
    fi
  done
  echo
  read -r -p '  Service name (blank = cancel): ' svc || return 0
  [[ -n "$svc" ]] || return 0
  [[ "$svc" =~ ^[a-zA-Z0-9_.@-]+$ ]] || { echo 'Invalid service name.'; return 1; }
  read -r -p '  Action [start/stop/restart/status/enable/disable]: ' act || return 0
  case "$act" in
    start|stop|restart|enable|disable) systemctl "$act" "$svc" && ok "$act $svc: done" ;;
    status) systemctl --no-pager --full status "$svc" | sed -n '1,25p' ;;
    *) echo 'Invalid action.'; return 1 ;;
  esac
}
firewall_menu(){
  local f p sshp
  command -v ufw >/dev/null 2>&1 || { echo 'Installing UFW...'; pkg_install ufw >>"$AUTOFIX_LOG" 2>&1 || { echo 'Could not install UFW.'; return 1; }; }
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'FIREWALL (UFW)' 'SSH IS ALWAYS ALLOWED BEFORE ENABLING'
    printf '  [1] Status\n  [2] Enable with Hero Cloud preset (SSH, 80, 443, 8080, 2022, 25565)\n  [3] Allow a port\n  [4] Deny a port\n  [5] Disable firewall\n  [0] Back\n\n'
    read -r -p '  Select: ' f || return 0
    case "$f" in
      1) ufw status verbose || true ;;
      2)
        sshp="$(ss -tnlp 2>/dev/null | awk '/sshd/ {n=split($4,a,":"); print a[n]; exit}')"; [[ "$sshp" =~ ^[0-9]+$ ]] || sshp=22
        ufw allow "${sshp}/tcp" && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 8080/tcp && ufw allow 2022/tcp && ufw allow 25565/tcp
        ufw --force enable && ok "Firewall enabled (SSH port $sshp allowed)." ;;
      3|4)
        read -r -p '  Port or port/proto (e.g. 25565 or 19132/udp): ' p || continue
        [[ "$p" =~ ^[0-9]{1,5}(/(tcp|udp))?$ ]] || { echo 'Invalid port.'; sleep 1; continue; }
        if [[ "$f" == 3 ]]; then ufw allow "$p"; else ufw deny "$p"; fi ;;
      5) ufw disable ;;
      0) return 0 ;;
      *) echo 'Invalid option.'; sleep 1; continue ;;
    esac
    pause
  done
}
swap_setup(){
  local gb avail
  swapon --show 2>/dev/null; free -h | sed -n '1,3p'
  [[ -e /swapfile ]] && { echo '/swapfile already exists; remove it manually first.'; return 1; }
  read -r -p '  Swap size in GB (1-16): ' gb || return 0
  [[ "$gb" =~ ^[0-9]+$ ]] && (( gb >= 1 && gb <= 16 )) || { echo 'Invalid size.'; return 1; }
  avail="$(df -P / | awk 'NR==2 {print int($4/1048576)}')"
  (( avail > gb + 2 )) || { echo "Not enough free disk space (${avail}GB free)."; return 1; }
  fallocate -l "${gb}G" /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=$((gb*1024)) status=progress
  chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile || { rm -f /swapfile; echo 'Swap is not supported on this VPS type (container).'; return 1; }
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  ok "${gb}GB swap enabled."
}
enable_bbr(){
  modprobe tcp_bbr 2>/dev/null || true
  grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || { echo 'BBR is not available on this kernel/VPS type.'; return 1; }
  printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' > /etc/sysctl.d/99-hero-bbr.conf
  sysctl --system >/dev/null 2>&1 || true
  ok "TCP congestion control: $(sysctl -n net.ipv4.tcp_congestion_control)"
}
system_menu(){
  local s
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'SYSTEM CENTER' 'AUTOFIX • DIAGNOSTICS • SERVICES • FIREWALL'
    printf '  %b[1]%b AutoFix — scan & repair everything\n  %b[2]%b Diagnostics report\n  %b[3]%b AutoFix log\n  %b[4]%b Update OS packages\n  %b[5]%b Services manager\n  %b[6]%b Firewall (UFW)\n  %b[7]%b Swap manager\n  %b[8]%b Enable BBR (faster network)\n  %b[0]%b Back\n\n' \
      "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$WHITE" "$NC"
    printf '  %b[9]%b Turbo install mode: %s\n\n' "$CYAN" "$NC" "$(turbo_enabled && echo ON || echo OFF)"
    read -r -p '  Select: ' s || return 0
    case "$s" in
      1) system_autofix ;;
      2) system_diagnostics ;;
      3) echo; tail -n 80 "$AUTOFIX_LOG" 2>/dev/null || true; pause ;;
      4) run_with_autofix os_update || true; pause ;;
      5) services_manager || true; pause ;;
      6) firewall_menu ;;
      7) swap_setup || true; pause ;;
      8) enable_bbr || true; pause ;;
      9) turbo_toggle || true; pause ;;
      0) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

# ───────────── CONTAINER (7): Docker ─────────────
docker_install(){
  . /etc/os-release
  if command -v docker >/dev/null 2>&1; then systemctl enable --now docker >/dev/null 2>&1 || true; ok 'Docker is already installed.'; return 0; fi
  wait_for_apt || true
  apt-get update -y && pkg_install ca-certificates curl gnupg || return 1
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc || return 1
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} ${VERSION_CODENAME} stable" > /etc/apt/sources.list.d/docker.list
  apt-get update -y && pkg_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || {
    echo 'Docker repository install failed; falling back to the distro docker.io package.'
    rm -f /etc/apt/sources.list.d/docker.list; apt-get update -y; pkg_install docker.io || return 1
  }
  systemctl enable --now docker && ok 'Docker installed and running.'
}
docker_need(){ command -v docker >/dev/null 2>&1 || { echo 'Docker is not installed. Use option [1] first.'; return 1; }; }
docker_ctl(){
  local act="$1" name
  docker_need || return 1
  docker ps -a --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'
  read -r -p "  Container name to $act: " name || return 0
  [[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || { echo 'Invalid container name.'; return 1; }
  case "$act" in
    logs) docker logs --tail 80 "$name" ;;
    rm) confirm_yes "Permanently remove container $name?" && docker rm -f "$name" ;;
    *) docker "$act" "$name" ;;
  esac
}
portainer_install(){
  docker_need || return 1
  docker ps -a --format '{{.Names}}' | grep -qx portainer && { echo 'Portainer already exists.'; return 1; }
  docker volume create portainer_data >/dev/null
  docker run -d --name portainer --restart=always -p 9443:9443 -v /var/run/docker.sock:/var/run/docker.sock -v portainer_data:/data portainer/portainer-ce:latest \
    && ok 'Portainer started: https://YOUR-IP:9443 (create the admin user within 5 minutes).'
}
container_menu(){
  local c
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'CONTAINER CENTER' 'DOCKER • PORTAINER • INCUS'
    printf '  [1] Install Docker\n  [2] List containers\n  [3] List images\n  [4] Start / Stop / Restart a container\n  [5] Container logs\n  [6] Remove a container\n  [7] Install Portainer (web UI)\n  [8] Clean unused Docker data\n  [9] Incus / LXC manager\n  [0] Back\n\n'
    read -r -p '  Select: ' c || return 0
    case "$c" in
      1) run_with_autofix docker_install || true; pause ;;
      2) docker_need && docker ps -a; pause ;;
      3) docker_need && docker images; pause ;;
      4) read -r -p '  Action [start/stop/restart]: ' c || continue
         if [[ "$c" =~ ^(start|stop|restart)$ ]]; then docker_ctl "$c" || true; else echo 'Invalid action.'; fi; pause ;;
      5) docker_ctl logs || true; pause ;;
      6) docker_ctl rm || true; pause ;;
      7) portainer_install || true; pause ;;
      8) docker_need && confirm_yes 'Remove stopped containers, unused networks and dangling images?' && docker system prune -f; pause ;;
      9) incus_manager ;;
      0) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

# ───────────── NEW MODULE (8): custom Hero Cloud tools ─────────────
BACKUP_DIR='/root/hero-cloud-backups'
env_value(){ grep -E "^$2=" "$1" 2>/dev/null | head -n1 | cut -d= -f2- | sed -e 's/^["'"'"']//' -e 's/["'"'"']$//'; }
backup_center(){
  local panel='/var/www/pterodactyl' stamp dest cnf db user pass host
  stamp="$(date +%Y%m%d-%H%M%S)"; dest="$BACKUP_DIR/$stamp"
  install -d -m 0700 "$BACKUP_DIR"
  echo "  [1] Create backup now   [2] List backups   [0] Back"
  read -r -p '  Select: ' db || return 0
  case "$db" in
    2) ls -lh "$BACKUP_DIR" 2>/dev/null || echo 'No backups yet.'; return 0 ;;
    1) ;;
    *) return 0 ;;
  esac
  install -d -m 0700 "$dest"
  if [[ -d "$panel" ]]; then
    echo 'Backing up Pterodactyl panel files...'
    tar -czf "$dest/pterodactyl-files.tar.gz" --exclude='node_modules' --exclude='storage/logs' -C /var/www pterodactyl || echo 'Panel file backup had warnings.'
    if [[ -f "$panel/.env" ]] && command -v mysqldump >/dev/null 2>&1; then
      db="$(env_value "$panel/.env" DB_DATABASE)"; user="$(env_value "$panel/.env" DB_USERNAME)"
      pass="$(env_value "$panel/.env" DB_PASSWORD)"; host="$(env_value "$panel/.env" DB_HOST)"; host="${host:-127.0.0.1}"
      cnf="$(mktemp)"; chmod 600 "$cnf"
      printf '[client]\nuser=%s\npassword=%s\nhost=%s\n' "$user" "$pass" "$host" > "$cnf"
      echo 'Dumping panel database...'
      mysqldump --defaults-extra-file="$cnf" --single-transaction "$db" 2>/dev/null | gzip > "$dest/pterodactyl-db.sql.gz" || echo 'Database dump failed.'
      rm -f "$cnf"
    fi
  fi
  [[ -d /etc/pterodactyl ]] && tar -czf "$dest/wings-config.tar.gz" -C /etc pterodactyl 2>/dev/null || true
  [[ -d /etc/nginx/sites-available ]] && tar -czf "$dest/nginx-sites.tar.gz" -C /etc/nginx sites-available 2>/dev/null || true
  chmod -R go-rwx "$dest"
  ok "Backup saved: $dest"; ls -lh "$dest"
}
ssl_setup(){
  local domain email
  read -r -p '  Domain (e.g. panel.example.com): ' domain || return 0
  [[ "$domain" =~ ^([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}$ ]] || { echo 'Invalid domain.'; return 1; }
  read -r -p '  Email for Let'"'"'s Encrypt notices: ' email || return 0
  [[ "$email" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[a-zA-Z]{2,}$ ]] || { echo 'Invalid email.'; return 1; }
  pkg_install certbot python3-certbot-nginx >>"$AUTOFIX_LOG" 2>&1 || { echo 'Could not install certbot.'; return 1; }
  certbot --nginx -d "$domain" --non-interactive --agree-tos -m "$email" --redirect
}
database_manager(){
  local db user pw
  command -v mysql >/dev/null 2>&1 || { echo 'MariaDB/MySQL is not installed.'; return 1; }
  read -r -p '  New database name (letters, numbers, _): ' db || return 0
  [[ "$db" =~ ^[a-zA-Z0-9_]{1,48}$ ]] || { echo 'Invalid database name.'; return 1; }
  read -r -p '  New database user: ' user || return 0
  [[ "$user" =~ ^[a-zA-Z0-9_]{1,32}$ ]] || { echo 'Invalid user name.'; return 1; }
  pw="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24 || true)"
  mysql -e "CREATE DATABASE IF NOT EXISTS \`$db\`; CREATE USER IF NOT EXISTS '$user'@'127.0.0.1' IDENTIFIED BY '$pw'; GRANT ALL PRIVILEGES ON \`$db\`.* TO '$user'@'127.0.0.1'; FLUSH PRIVILEGES;" \
    || { echo 'MySQL command failed (run as root with socket authentication).'; return 1; }
  ok 'Database created.'
  printf '  Database: %s\n  User:     %s\n  Password: %s\n  Host:     127.0.0.1\n  (Save the password now; it is not stored.)\n' "$db" "$user" "$pw"
}
nginx_manager(){
  local n
  command -v nginx >/dev/null 2>&1 || { echo 'Nginx is not installed.'; return 1; }
  printf '  [1] Test config  [2] Reload  [3] Enabled sites  [4] Error log  [0] Back\n'
  read -r -p '  Select: ' n || return 0
  case "$n" in
    1) nginx -t ;;
    2) nginx -t && systemctl reload nginx && ok 'Nginx reloaded.' ;;
    3) ls -l /etc/nginx/sites-enabled /etc/nginx/conf.d 2>/dev/null ;;
    4) tail -n 60 /var/log/nginx/error.log 2>/dev/null || echo 'No error log.' ;;
  esac
}
fail2ban_setup(){
  pkg_install fail2ban >>"$AUTOFIX_LOG" 2>&1 || { echo 'Could not install fail2ban.'; return 1; }
  install -d /etc/fail2ban/jail.d
  printf '[sshd]\nenabled = true\nbackend = systemd\nmaxretry = 5\nfindtime = 10m\nbantime = 1h\n' > /etc/fail2ban/jail.d/hero-cloud.local
  systemctl enable --now fail2ban && systemctl restart fail2ban && ok 'Fail2ban active (SSH: 5 failures = 1 hour ban).'
  fail2ban-client status sshd 2>/dev/null || true
}
new_module_menu(){
  local m
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'NEW MODULE • Hero-Cloud-V3 TOOLS' 'BACKUP • SSL • DATABASE • NGINX • SECURITY'
    printf '  %b[1]%b Backup Center (panel files + database)\n  %b[2]%b SSL certificate (Let'"'"'s Encrypt)\n  %b[3]%b Database creator (MariaDB)\n  %b[4]%b Nginx manager\n  %b[5]%b Open ports viewer\n  %b[6]%b Fail2ban (SSH brute-force protection)\n  %b[7]%b Cloudflare DNS / Tunnel\n  %b[0]%b Back\n\n' \
      "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$WHITE" "$NC"
    read -r -p '  Select: ' m || return 0
    case "$m" in
      1) backup_center || true; pause ;;
      2) run_with_autofix ssl_setup || true; pause ;;
      3) database_manager || true; pause ;;
      4) nginx_manager || true; pause ;;
      5) ss -tulpn 2>/dev/null | head -40 || true; pause ;;
      6) run_with_autofix fail2ban_setup || true; pause ;;
      7) toolbox_menu ;;
      0) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

# ───────────── EXTRAS (9) ─────────────
install_shortcut(){
  if [[ -f "${BASH_SOURCE[0]:-$0}" ]]; then
    install -m 0755 "${BASH_SOURCE[0]:-$0}" /usr/local/bin/hero && ok 'Shortcut installed. Type: hero'
  else echo 'Script file path not found (it was piped). Save the script to a file, then run this option.'; return 1; fi
}
extras_menu(){
  local e v
  while true; do
    page_transition; clear 2>/dev/null || true
    big_panel_header 'EXTRAS' 'SPEEDTEST • TOOLS • TIMEZONE • HOSTNAME • CLEANUP'
    printf '  %b[1]%b Speedtest\n  %b[2]%b Install handy tools (htop, ncdu, tmux, jq...)\n  %b[3]%b Change timezone\n  %b[4]%b Change hostname\n  %b[5]%b Clean disk (apt cache, old logs)\n  %b[6]%b Install "hero" shortcut command\n  %b[7]%b Public IP & DNS check\n  %b[0]%b Back\n\n' \
      "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$CYAN" "$NC" "$WHITE" "$NC"
    printf '  %b[8]%b Update Hero Cloud from GitHub\n\n' "$CYAN" "$NC"
    read -r -p '  Select: ' e || return 0
    case "$e" in
      1) command -v speedtest-cli >/dev/null 2>&1 || pkg_install speedtest-cli >>"$AUTOFIX_LOG" 2>&1 || echo 'Could not install speedtest-cli.'
         command -v speedtest-cli >/dev/null 2>&1 && speedtest-cli --simple || true; pause ;;
      2) run_with_autofix tools_install || true; pause ;;
      3) read -r -p '  Timezone (e.g. Asia/Kolkata): ' v || continue
         if timedatectl list-timezones 2>/dev/null | grep -qx "$v"; then timedatectl set-timezone "$v" && ok "Timezone: $v"; else echo 'Unknown timezone.'; fi; pause ;;
      4) read -r -p '  New hostname: ' v || continue
         if [[ "$v" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]]; then hostnamectl set-hostname "$v" && ok "Hostname: $v"; else echo 'Invalid hostname.'; fi; pause ;;
      5) df -h / | sed -n '2p'; apt-get autoremove -y >/dev/null 2>&1 || true; apt-get clean || true
         journalctl --vacuum-size=100M >/dev/null 2>&1 || true; df -h / | sed -n '2p'; ok 'Cleanup complete.'; pause ;;
      6) install_shortcut || true; pause ;;
      7) printf '  Public IPv4: %s\n' "$(curl -4fsS --max-time 5 https://api.ipify.org 2>/dev/null || echo unavailable)"
         getent hosts github.com >/dev/null 2>&1 && ok '  DNS resolution: OK' || echo '  DNS resolution: FAILED'; pause ;;
      8) hero_self_update || true; pause ;;
      0) return 0 ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}
hero_self_update(){
  local url tmp
  url="$(cat /etc/hero-cloud/source 2>/dev/null || true)"
  if [[ -z "$url" ]]; then read -r -p '  Raw GitHub URL of the script: ' url || return 1; fi
  [[ "$url" =~ ^https://raw\.githubusercontent\.com/[A-Za-z0-9._/-]+$ ]] || { echo '  Invalid raw.githubusercontent.com URL.'; return 1; }
  tmp="$(mktemp)"
  curl -fsSL --retry 3 "$url" -o "$tmp" || { rm -f "$tmp"; echo '  Download failed.'; return 1; }
  head -n1 "$tmp" | grep -q '^#!' && bash -n "$tmp" || { rm -f "$tmp"; echo '  Downloaded file failed its safety check; nothing changed.'; return 1; }
  install -d -m 0755 /etc/hero-cloud; printf '%s\n' "$url" > /etc/hero-cloud/source
  install -m 0755 "$tmp" /usr/local/bin/hero; rm -f "$tmp"
  ok '  ✓ Updated. Exit with [0] → [1], then start again with:  sudo hero'
}
tools_install(){ wait_for_apt || true; apt-get update -y && pkg_install htop ncdu tmux git unzip zip nano jq net-tools figlet dnsutils bc; }

# ───────────── Shutdown (0) ─────────────
shutdown_menu(){
  local s c
  printf '\n  [1] Exit Hero Cloud\n  [2] Reboot this VPS\n  [3] Power off this VPS\n  [0] Cancel\n\n'
  read -r -p '  Select: ' s || exit 0
  case "$s" in
    1) printf '\n%bHero Cloud closed. Type "hero" or run the script again to return.%b\n' "$GREEN" "$NC"; exit 0 ;;
    2|3)
      read -r -p '  Type YES to confirm: ' c || return 0
      [[ "$c" == YES ]] || { echo 'Cancelled.'; sleep 1; return 0; }
      if [[ "$s" == 2 ]]; then systemctl reboot; else systemctl poweroff; fi; exit 0 ;;
    *) return 0 ;;
  esac
}

# ───────────── AMP (licensed) and MineOS (best-effort) ─────────────
amp_manager(){ manager_action 'AMP (CUBECODERS) — LICENSE REQUIRED' amp_install amp_update amp_uninstall amp_status; }
amp_install(){
  local tmp
  command -v ampinstmgr >/dev/null 2>&1 && { echo 'AMP is already installed. Choose Update.'; return 1; }
  echo 'AMP needs a valid CubeCoders licence key; the official installer will ask for it.'
  confirm_yes 'Download and run the official AMP installer (getamp.sh)?' || { echo 'Cancelled.'; return 0; }
  tmp="$(mktemp)"
  curl -fsSL https://getamp.sh -o "$tmp" || { rm -f "$tmp"; echo 'Download failed.'; return 1; }
  bash -n "$tmp" || { rm -f "$tmp"; echo 'Installer failed its syntax check.'; return 1; }
  bash "$tmp"; local rc=$?
  rm -f "$tmp"; return "$rc"
}
amp_update(){ command -v ampinstmgr >/dev/null 2>&1 || { echo 'AMP is not installed.'; return 1; }; ampinstmgr upgradeall; }
amp_uninstall(){ echo 'Remove AMP with the official instructions: https://github.com/CubeCoders/AMP/wiki (AMP data is not touched here).'; return 0; }
amp_status(){ if command -v ampinstmgr >/dev/null 2>&1; then ampinstmgr status 2>/dev/null || ampinstmgr -s 2>/dev/null || echo 'ampinstmgr found.'; else echo 'AMP: NOT INSTALLED'; fi; }

mineos_manager(){ manager_action 'MINEOS (LEGACY) — BEST EFFORT' mineos_install mineos_update mineos_uninstall mineos_status; }
mineos_install(){
  local dir='/usr/games/minecraft'
  [[ -d "$dir" ]] && { echo 'MineOS directory exists. Choose Update.'; return 1; }
  wait_for_apt || true
  apt-get update -y && pkg_install git curl rsync screen build-essential openjdk-17-jre-headless nodejs npm openssl || return 1
  git clone --depth 1 https://github.com/hexparrot/mineos-node.git "$dir" || return 1
  cd "$dir" || return 1
  git config core.filemode false
  chmod +x generate-sslcert.sh mineos_console.js webui.js 2>/dev/null || true
  ln -sf "$dir/mineos_console.js" /usr/local/bin/mineos
  cp -n mineos.conf /etc/mineos.conf 2>/dev/null || true
  ./generate-sslcert.sh || true
  npm install --omit=dev || return 1
  if [[ -f init/systemd_conf ]]; then cp init/systemd_conf /etc/systemd/system/mineos.service; systemctl daemon-reload; systemctl enable --now mineos || true; fi
  ok 'MineOS installed. Web UI: https://YOUR-IP:8443 — log in with a Linux user account.'
}
mineos_update(){ [[ -d /usr/games/minecraft/.git ]] || { echo 'MineOS not installed.'; return 1; }; (cd /usr/games/minecraft && git pull --ff-only && npm install --omit=dev); systemctl restart mineos 2>/dev/null || true; }
mineos_uninstall(){
  [[ -d /usr/games/minecraft ]] || { echo 'MineOS not installed.'; return 1; }
  confirm_yes 'Remove MineOS program files (server data in /var/games/minecraft is kept)?' || { echo 'Cancelled.'; return 0; }
  systemctl disable --now mineos 2>/dev/null || true; rm -f /etc/systemd/system/mineos.service /usr/local/bin/mineos; systemctl daemon-reload
  rm -rf -- /usr/games/minecraft; ok 'MineOS program files removed.'
}
mineos_status(){ if [[ -d /usr/games/minecraft ]]; then echo 'MineOS files: FOUND'; systemctl --no-pager status mineos 2>/dev/null | sed -n '1,12p' || true; else echo 'MineOS: NOT INSTALLED'; fi; }


rm -f "$TURBO_APT" "$TURBO_DPKG" 2>/dev/null || true
trap ':' INT
hero_intro
while true; do
  dashboard
  read -r -p $'  \xe2\xae\x9c Enter Option (0-9): ' choice || { echo; exit 0; }
  case "$choice" in
    1) safe_call vps_menu ;;
    2) safe_call panel_menu ;;
    3) safe_call wings_menu ;;
    4) safe_call toolbox_menu ;;
    5) safe_call theme_menu ;;
    6) safe_call system_menu ;;
    7) safe_call container_menu ;;
    8) safe_call new_module_menu ;;
    9) safe_call extras_menu ;;
    0) shutdown_menu ;;
    *) echo 'Invalid option. Choose 0-9.'; sleep 1 ;;
  esac
done
