#!/usr/bin/env bash
# Run as root on a disposable Debian VM. All fixtures live under a temporary base.
set -eu
[[ "$EUID" == 0 ]] || { echo "Run as root on a test VM" >&2; exit 1; }
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/lib/helpers/fs_path.sh"
source "$repo/lib/helpers/fs_permissions.sh"
log() { echo "$*"; }
expand_path_vars() { printf '%s\n' "$1"; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
chmod 711 "$work"
base="$work/project"
app="$base/invoiceninja"
export INM_EXEC_USER=www-data INM_EXEC_GROUP=www-data INM_SPINNER=off
export INM_PATH_BASE_DIR="$base" INM_CACHE_LOCAL_DIR=./.cache
mkdir -p "$app"/{storage,bootstrap/cache,public} "$base"/{.cache,.inmanage}
touch "$app"/{artisan,.env,public/index.php} "$base/.inmanage/history.log"
cat > "$base/.inmanage/.env.inmanage" <<CONFIG
INM_PATH_BASE_DIR="$base/"
INM_PATH_APP_DIR="./invoiceninja"
INM_EXEC_USER=www-data
INM_EXEC_GROUP=www-data
INM_CACHE_LOCAL_DIR=./.cache
INM_CACHE_GLOBAL_DIR="$base/.global"
CONFIG
chown -R www-data:www-data "$base"
mkdir "$app/storage/deep files"
touch "$work/external" "$base/unrelated"
ln -s "$work/external" "$app/storage/link"
ln "$work/external" "$app/storage/hardlink"
files=("$app/storage/deep files" "$app/storage/deep files/job" "$app/bootstrap/cache/view" "$base/.cache/item")
touch "${files[@]:1}"
check_owner() {
    local expected="$1" path
    shift
    for path in "$@"; do
        [[ "$(_fs_get_owner "$path")" == "$expected" ]] || { stat "$path"; exit 1; }
    done
}
cd "$base"
DRY_RUN=true fs_repair_runtime_ownership "$app"
check_owner root:root "${files[@]}"
chgrp www-data "${files[1]}"
chown www-data:root "${files[2]}"
fs_repair_runtime_ownership "$app"
check_owner www-data:www-data "${files[@]}"
check_owner root:root "$work/external" "$base/unrelated"
# Repeated runs, missing trees and a cache configured as the project itself.
INM_CACHE_LOCAL_DIR=. fs_repair_runtime_ownership "$app"
check_owner root:root "$base/unrelated"
mkdir "$base/empty"
ln -s "$work" "$base/empty/storage"
ln -s "$work" "$base/empty/bootstrap"
INM_CACHE_LOCAL_DIR="$work" fs_repair_runtime_ownership "$base/empty"
check_owner root:root "$work/external"
# A failing repair must not report success.
if (INM_EXEC_GROUP=missing-inm-test-group fs_repair_runtime_ownership "$app" >/dev/null 2>&1); then
    exit 1
fi

health() {
    "$repo/inmanage.sh" core health --override-enforced-user --format=full "$@" >"$work/report" 2>&1 ||
        { cat "$work/report"; exit 1; }
}
chown root:root "${files[@]}"
health --checks=PERM
health --checks=PERM --fix-permissions --dry-run
health --checks=CLI,PERM --exclude=PERM --fix-permissions
check_owner root:root "${files[@]}"
health --checks=PERM --fix-permissions
grep -q 'Checked runtime ownership' "$work/report"
check_owner www-data:www-data "${files[@]}"
check_owner root:root "$work/external" "$base/unrelated"
echo 'Runtime ownership checks passed'
