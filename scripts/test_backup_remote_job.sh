#!/usr/bin/env bash
# Exercise a configured copy against local stand-ins for the SSH client tools.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir bin source destination
printf 'archive\n' > "source/invoice test.tar.gz"
printf 'checksum\n' > "source/invoice test.tar.gz.sha256"
printf 'older\n' > destination/older
cat > bin/ssh <<'SSH'
#!/usr/bin/env bash
set -eu
[[ "$1 $2 $3" == "-o Port=2244 backup@example.test" ]]
shift 3
bash -c "$*"
SSH
cat > bin/scp <<'SCP'
#!/usr/bin/env bash
set -eu
[[ "$1 $2" == "-o Port=2244" ]]
cp "${3#*:}" "$4"
SCP
chmod +x bin/*
sed -e 's/^REMOTE_USER=.*/REMOTE_USER=backup/' \
    -e 's/^REMOTE_HOST=.*/REMOTE_HOST=example.test/' \
    -e 's/^SSH_PORT=.*/SSH_PORT=2244/' \
    -e 's|^LOCAL_BASE=.*|LOCAL_BASE="$PWD/destination"|' \
    -e 's|^REMOTE_FILES=(|REMOTE_FILES=("$PWD/source/invoice test.tar.gz" "$PWD/source/invoice test.tar.gz.sha256" "$PWD/source/missing"|' \
    "$repo/templates/backup_remote_job.sh" > pull.sh
PATH="$work/bin:$PATH" bash pull.sh > report
grep -q 'missing.*not found' report
for file in source/*; do
    cmp "$file" "destination/${file##*/}"
done
grep -qx older destination/older
echo 'Remote backup file selection passed'
