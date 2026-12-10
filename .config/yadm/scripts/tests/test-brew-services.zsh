#!/usr/bin/env zsh
# Test Homebrew service restarts and firewall refreshes without touching live services.
emulate -LR zsh
setopt err_exit err_return

source "${0:A:h:h}/lib/brew-services.zsh"

local sandbox=$(mktemp -d "${TMPDIR:-/tmp}/brew-services-test.XXXXXXXX")
sandbox=${sandbox:A}
trap 'rm -rf -- "$sandbox"' EXIT

local mock_brew_prefix="$sandbox/homebrew"
local mock_brew_cellar="$mock_brew_prefix/Cellar"
mkdir -p \
  "$mock_brew_cellar/nginx/1.31.11/bin" \
  "$mock_brew_cellar/node_exporter/1.13.1/bin" \
  "$mock_brew_cellar/redis/8.0.0/bin" \
  "$mock_brew_prefix/opt"
touch \
  "$mock_brew_cellar/nginx/1.31.11/bin/nginx" \
  "$mock_brew_cellar/node_exporter/1.13.1/bin/node_exporter" \
  "$mock_brew_cellar/redis/8.0.0/bin/redis-server"
chmod +x \
  "$mock_brew_cellar/nginx/1.31.11/bin/nginx" \
  "$mock_brew_cellar/node_exporter/1.13.1/bin/node_exporter" \
  "$mock_brew_cellar/redis/8.0.0/bin/redis-server"
ln -s "$mock_brew_cellar/nginx/1.31.11" "$mock_brew_prefix/opt/nginx"
ln -s "$mock_brew_cellar/node_exporter/1.13.1" "$mock_brew_prefix/opt/node_exporter"
ln -s "$mock_brew_cellar/redis/8.0.0" "$mock_brew_prefix/opt/redis"

local mock_fw="$sandbox/socketfilterfw"
cat > "$mock_fw" <<'SH'
#!/bin/sh
case "$1" in
  --getglobalstate) printf '%s\n' "$MOCK_FW_STATE" ;;
  --listapps) printf '%s\n' "$MOCK_FW_APPS" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$mock_fw"
_brew_services_fw="$mock_fw"

local -a restarts warnings notes
local mock_services_json mock_info_json mock_lsof_nginx mock_lsof_node_exporter
local fw_managed=0 fail_restart_name=''
local fw_log="$sandbox/fw.log"

fail() { print -u2 -- "FAIL: $*"; exit 1; }
_update_warn() { warnings+=("$*"); }
_update_note() { notes+=("$*"); }
reset_fw_log() { : > "$fw_log"; }
fw_calls() { [[ -s $fw_log ]] && cat "$fw_log" || true; }

brew() {
  case "$1 $2" in
    '--prefix ') print -r -- "$mock_brew_prefix" ;;
    '--cellar ') print -r -- "$mock_brew_cellar" ;;
    'services info') print -r -- "$mock_services_json" ;;
    'services restart')
      restarts+=("$3")
      if [[ $3 == "$fail_restart_name" ]]; then
        return 1
      fi
      ;;
    'info --json=v2') print -r -- "$mock_info_json" ;;
    *) fail "unexpected brew invocation: $*" ;;
  esac
}

lsof() {
  local pid=$6
  case "$pid" in
    1001) print -r -- "$mock_lsof_nginx" ;;
    1002) print -r -- "$mock_lsof_node_exporter" ;;
    *) return 1 ;;
  esac
}

sudo() {
  shift # drop socketfilterfw path
  print -r -- "$*" >> "$fw_log"
  if (( fw_managed )); then
    print -r -- 'Firewall settings cannot be modified from command line on managed Mac computers.'
    return 0
  fi
  return 0
}

# 1. Upgraded started service refreshes firewall rules on an unmanaged Mac and restarts.
cat > "$sandbox/before.json" <<'JSON'
{"formulae":[
  {"name":"nginx","installed":[{"version":"1.31.10"}]},
  {"name":"node_exporter","installed":[{"version":"1.13.1"}]},
  {"name":"redis","installed":[{"version":"7.4.0"}]}
]}
JSON
mock_services_json='[
  {"name":"nginx","status":"started","pid":1001},
  {"name":"node_exporter","status":"started","pid":1002},
  {"name":"redis","status":"none","pid":null}
]'
mock_info_json='{"formulae":[
  {"name":"nginx","installed":[{"version":"1.31.11"}]},
  {"name":"node_exporter","installed":[{"version":"1.13.1"}]}
]}'
mock_lsof_nginx=$'p1001\nftxt\nn'"$mock_brew_cellar/nginx/1.31.10/bin/nginx"
mock_lsof_node_exporter=$'p1002\nftxt\nn'"$mock_brew_cellar/node_exporter/1.13.1/bin/node_exporter"
export MOCK_FW_STATE='Firewall is enabled. (State = 1)'
export MOCK_FW_APPS="Total number of apps = 2 
1 : $mock_brew_cellar/nginx/1.31.10/bin/nginx 
             (Allow incoming connections)
2 : $mock_brew_cellar/node_exporter/1.13.1/bin/node_exporter 
             (Allow incoming connections)"

restarts=() warnings=() notes=()
reset_fw_log
restart_upgraded_brew_services "$sandbox/before.json"
local -a logged_fw=("${(@f)$(fw_calls)}")
logged_fw=("${(@)logged_fw:#}")
[[ ${(j:,:)restarts} == 'nginx' ]] || fail "expected only nginx restart, got: ${restarts[*]}"
(( ${#logged_fw} == 3 )) || fail "expected 3 firewall calls, got: ${#logged_fw} (${logged_fw[*]})"
[[ $logged_fw[1] == "--add $mock_brew_cellar/nginx/1.31.11/bin/nginx" ]] || fail "wrong --add call: $logged_fw[1]"
[[ $logged_fw[2] == "--unblockapp $mock_brew_cellar/nginx/1.31.11/bin/nginx" ]] || fail "wrong --unblockapp call: $logged_fw[2]"
[[ $logged_fw[3] == "--remove $mock_brew_cellar/nginx/1.31.10/bin/nginx" ]] || fail "wrong --remove call: $logged_fw[3]"
[[ ${#warnings} -eq 0 ]] || fail "unexpected warnings: ${warnings[*]}"
[[ $notes[1] == 'restarted nginx' ]] || fail "wrong note: ${notes[*]}"
print 'PASS: upgraded started service refreshes firewall and restarts'

# 2. Managed Mac skips remaining firewall calls without warnings and still restarts.
fw_managed=1
restarts=() warnings=() notes=()
reset_fw_log
restart_upgraded_brew_services "$sandbox/before.json"
logged_fw=("${(@f)$(fw_calls)}")
logged_fw=("${(@)logged_fw:#}")
[[ ${(j:,:)restarts} == 'nginx' ]] || fail "managed Mac did not restart nginx"
(( ${#logged_fw} == 1 )) || fail "managed Mac should stop after first managed message, got: ${#logged_fw}"
(( ${#warnings} == 0 )) || fail "managed Mac produced warnings: ${warnings[*]}"
print 'PASS: managed Mac handles read-only firewall cleanly'

# 3. Stale running executable is detected even without a before snapshot.
fw_managed=0
export MOCK_FW_STATE='Firewall is disabled. (State = 0)'
restarts=() warnings=() notes=()
reset_fw_log
restart_upgraded_brew_services "$sandbox/missing.json"
[[ ${(j:,:)restarts} == 'nginx' ]] || fail "stale exec not detected without snapshot: ${restarts[*]}"
[[ ! -s $fw_log ]] || fail "disabled firewall should not be modified"
print 'PASS: stale running binary triggers restart without snapshot'

# 4. Up-to-date running services do nothing.
cat > "$sandbox/current.json" <<'JSON'
{"formulae":[
  {"name":"nginx","installed":[{"version":"1.31.11"}]},
  {"name":"node_exporter","installed":[{"version":"1.13.1"}]}
]}
JSON
mock_lsof_nginx=$'p1001\nftxt\nn'"$mock_brew_cellar/nginx/1.31.11/bin/nginx"
restarts=() warnings=() notes=()
reset_fw_log
restart_upgraded_brew_services "$sandbox/current.json"
(( ${#restarts} == 0 && ${#warnings} == 0 && ${#notes} == 0 )) && [[ ! -s $fw_log ]] ||
  fail "up-to-date services triggered unexpected actions"
print 'PASS: up-to-date services are skipped'

# 5. Failed restart warns and returns non-zero while still restarting other upgraded services.
cat > "$sandbox/both-old.json" <<'JSON'
{"formulae":[
  {"name":"nginx","installed":[{"version":"1.31.10"}]},
  {"name":"node_exporter","installed":[{"version":"1.13.0"}]}
]}
JSON
fail_restart_name='nginx'
restarts=() warnings=() notes=()
reset_fw_log
if restart_upgraded_brew_services "$sandbox/both-old.json"; then
  fail 'failed restart should return non-zero'
fi
[[ ${(j:,:)restarts} == 'nginx,node_exporter' ]] || fail "did not attempt both restarts: ${restarts[*]}"
(( ${#warnings} == 1 )) || fail "expected 1 warning, got: ${#warnings}"
[[ $notes[1] == 'restarted node_exporter' ]] || fail "wrong note after partial failure: ${notes[*]}"
print 'PASS: partial restart failure warns and reports remaining restarts'
