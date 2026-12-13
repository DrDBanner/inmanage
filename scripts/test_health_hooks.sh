#!/usr/bin/env bash
# Run as an unprivileged user with GNU timeout or gtimeout.
set -eu
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p .inmanage/hooks/health.d
hooks=.inmanage/hooks/health.d
export INM_SPINNER=off

health() {
    "$repo/inmanage.sh" core health --format=full "$@" >report 2>&1 || return $?
}

expect() {
    grep -Fq "$1" report || { cat report; exit 1; }
}

if health --checks=CUSTOM; then exit 1; fi
expect "No health hooks found"
rmdir "$hooks"
ln -s "$repo/templates" "$hooks"
if health --checks=CUSTOM; then exit 1; fi
expect 'outside the INmanage installation'
unlink "$hooks"
mkdir "$hooks"
cat > "$hooks/export.sh" <<'HOOK'
#!/usr/bin/env bash
[[ "$INM_HOOK_STAGE" == health && "$INM_HOOK_NAME" == export ]] || exit 2
[[ "$INM_HOOK_EVENT" == health-export && "$INM_HOOK_SCRIPT" == "$0" ]] || exit 2
touch ran
echo private-output >&2
HOOK
chmod +x "$hooks/export.sh"
health --checks=CUSTOM --dry-run
expect 'would run export.sh'
health --checks=CLI,CUSTOM --exclude=CUSTOM || :
[[ ! -e ran ]]
health --checks=CUSTOM
expect 'export.sh (exit 0)'
[[ -f ran ]]
if grep -q private-output report; then exit 1; fi

printf '#!/usr/bin/env bash\nexit 1\n' > "$hooks/check-1.sh"
chmod +x "$hooks/check-1.sh"
printf 'INM_EXEC_USER=%s\nINM_NOTIFY_HEARTBEAT_CHECK_INCLUDE=CUSTOM\nINM_NOTIFY_ENABLE=false\n' "$(id -un)" > .inmanage/.env.inmanage
health --notify-heartbeat
expect 'OK=1 WARN=1 ERR=0'
expect 'Aggregate status: WARN'

rm ran
health --checks=CUSTOM:check-1,CUSTOM:check-1
expect 'OK=0 WARN=1 ERR=0'
[[ ! -e ran ]]
health --checks=CUSTOM --exclude=CUSTOM:export
expect 'OK=0 WARN=1 ERR=0'
[[ ! -e ran ]]
health --checks=CLI,CUSTOM:export --exclude=CUSTOM
[[ ! -e ran ]]
health --checks=CUSTOM:export,CUSTOM:check-1 --exclude=CUSTOM:export --dry-run
expect 'would run check-1.sh'
if grep -q 'would run export.sh' report; then exit 1; fi
[[ ! -e ran ]]
if health --checks=CUSTOM:missing,CUSTOM:check-1; then exit 1; fi
expect 'Missing health hook: missing.sh'
for invalid in CUSTOM: CUSTOM:../export 'CUSTOM:*' CUSTOM:export:other; do
    if health --checks="$invalid"; then exit 1; fi
done
cp "$hooks/check-1.sh" "$hooks/Case.test.sh"
health --checks=custom:Case.test
expect 'Case.test.sh (exit 1)'
rm "$hooks/Case.test.sh"
cp "$hooks/export.sh" "$hooks/queue.sh"
printf 'INM_EXEC_USER=%s\nINM_NOTIFY_HEARTBEAT_CHECK_INCLUDE=CUSTOM:export,CUSTOM:check-1\nINM_NOTIFY_HEARTBEAT_CHECK_EXCLUDE=CUSTOM:export\nINM_NOTIFY_ENABLE=false\nINM_HEALTH_QUEUE_ENABLE=false\n' "$(id -un)" > .inmanage/.env.inmanage
health --notify-heartbeat
expect 'OK=0 WARN=1 ERR=0'
health --checks=CUSTOM:queue
expect 'Queue hook disabled'
[[ ! -e ran ]]
printf 'INM_EXEC_USER=%s\nINM_HEALTH_CHECK_INCLUDE=CUSTOM\nINM_HEALTH_CHECK_EXCLUDE=CUSTOM:queue,CUSTOM:export\n' "$(id -un)" > .inmanage/.env.inmanage
health
expect 'OK=0 WARN=1 ERR=0'
[[ ! -e ran ]]
printf 'INM_EXEC_USER=%s\nINM_HEALTH_QUEUE_ENABLE=true\n' "$(id -un)" > .inmanage/.env.inmanage
health --checks=CUSTOM:queue --exclude=CUSTOM:queue
[[ ! -e ran ]]
rm "$hooks/queue.sh"
health --checks=CUSTOM:export
[[ -f ran ]]
for code in 2 7; do
    printf '#!/usr/bin/env bash\nexit %s\n' "$code" > "$hooks/check-$code.sh"
    chmod +x "$hooks/check-$code.sh"
done
touch "$hooks/disabled.sh"
ln -s export.sh "$hooks/link.sh"
printf '#!/usr/bin/env bash\nsleep 30\n' > "$hooks/slow.sh"
chmod +x "$hooks/slow.sh"
if health --checks=CUSTOM; then exit 1; fi
expect 'check-1.sh (exit 1)'
expect 'check-2.sh (exit 2)'
expect 'check-7.sh (exit 7)'
expect 'disabled.sh must be a regular executable file'
expect 'link.sh must be a regular executable file'
expect 'slow.sh timed out or killed'
expect 'OK=1 WARN=1 ERR=5'

# Exercise the distributed template against controlled Artisan responses.
export INM_INSTALLATION_PATH="$work"
export INM_RUNTIME_PHP_BIN="$work/php"
cat > "$work/php" <<'PHP'
#!/usr/bin/env bash
[[ "$1 $2 $3" == "artisan queue:monitor redis:default" ]] || exit 3
cat report
exit "${artisan_exit:-0}"
PHP
chmod +x "$work/php"
check_queue() {
    local expected="$1" rc=0
    printf '%s\n' "$2" > report
    bash "$repo/templates/queue.sh" >/dev/null || rc=$?
    [[ "$rc" == "$expected" ]] || { echo "Expected $expected, got $rc for $2"; exit 1; }
}

check_queue 0 '[{"connection":"redis","queue":"default","pending":0,"size":150,"delayed":150}]'
check_queue 0 '[{"connection":"redis","queue":"default","pending":99}]'
check_queue 1 '[{"connection":"redis","queue":"default","pending":100}]'
check_queue 1 '[{"connection":"redis","queue":"default","pending":101}]'
check_queue 2 '[{"connection":"redis","queue":"default","size":0}]'
check_queue 2 '[{"connection":"redis","queue":"other","pending":0}]'
check_queue 2 '[{"connection":"redis","queue":"default","pending":null}]'
check_queue 2 '[{"connection":"redis","queue":"default","pending":-1}]'
check_queue 2 '[{"connection":"redis","queue":"default","pending":1.5}]'
check_queue 2 '[{"connection":"redis","queue":"default","pending":1e30}]'
check_queue 2 '[{"connection":"redis","queue":"default","pending":9223372036854775808}]'
check_queue 2 '[{"connection":"redis","queue":"default","pending":"0"}]'
check_queue 2 '[]'
check_queue 2 'invalid'
artisan_exit=1 check_queue 2 '[{"connection":"redis","queue":"default","pending":0}]'

# Stop at pre-install so this exercises the unattended path without deploying.
source "$repo/lib/helpers/hooks.sh"
source "$repo/lib/helpers/env_parse.sh"
source "$repo/lib/services/install.sh"
SCRIPT_DIR="$repo"
INM_CONFIG_ROOT=.inmanage
INM_PATH_BASE_DIR="$work/new"
INM_INSTALLATION_PATH="$work/new/invoiceninja"
mkdir -p "$work/new/.inmanage"
declare -A NAMED_ARGS=([provision]=true [force]=true)
log() { printf '%s\n' "$*" >> provision.log; }
get_latest_version() { echo test; }
assert_file_path() { [[ -f "$1" ]]; }
apply_inm_keys_from_provision() { :; }
resolve_env_paths() { :; }
run_hook() {
    [[ "$1" == pre-install ]] && touch reached-pre-install
    return 1
}
provision_case() {
    rm -f reached-pre-install
    printf '%s\n' "$1" > "$work/new/.inmanage/.env.provision"
    run_installation Provisioned </dev/null || :
}
target="$work/new/.inmanage/hooks/health.d/queue.sh"
provision_case 'APP_URL=https://example.com'
[[ -f reached-pre-install && ! -e "$target" ]]
if grep -q 'Provision file missing' provision.log; then exit 1; fi
provision_case 'INM_HEALTH_TEMPLATES=../queue'
[[ ! -e reached-pre-install && ! -e "$target" ]]
provision_case 'INM_HEALTH_TEMPLATES="queue"'
[[ -f reached-pre-install && -x "$target" ]]
cmp "$repo/templates/queue.sh" "$target"
echo '# local edit' >> "$target"
provision_case 'INM_HEALTH_TEMPLATES=queue'
[[ -f reached-pre-install ]]
grep -q 'local edit' "$target"
chmod -x "$target"
provision_case 'INM_HEALTH_TEMPLATES=queue'
[[ ! -e reached-pre-install ]]

# Auto-enable only a verified queue on fresh installs.
env_set() { printf '%s\n' "$2" > enabled; }
export INM_PATH_BASE_DIR="$work/auto"
export INM_INSTALLATION_PATH="$work"
export INM_RUNTIME_PHP_BIN="$work/php"
target="$work/auto/.inmanage/hooks/health.d/queue.sh"
printf 'QUEUE_CONNECTION=sync\n' > app.env
enable_fresh_queue_hook app.env
[[ ! -e enabled && ! -e "$target" ]]
printf 'QUEUE_CONNECTION=redis\n' > app.env
INM_HEALTH_QUEUE_ENABLE=false enable_fresh_queue_hook app.env
[[ ! -e enabled && ! -e "$target" ]]
echo 'invalid' > report
if enable_fresh_queue_hook app.env; then exit 1; fi
[[ ! -e enabled && ! -e "$target" ]]
echo '[{"connection":"redis","queue":"default","pending":101}]' > report
enable_fresh_queue_hook app.env
grep -qx 'INM_HEALTH_QUEUE_ENABLE=true' enabled
[[ -x "$target" ]]
rm enabled
enable_fresh_queue_hook app.env
[[ ! -e enabled ]]
