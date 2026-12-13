#!/usr/bin/env bash
# Copy to hooks/health.d/queue.sh and make executable. Edit these two values
# to match the asynchronous connection and queue consumed by your workers.
queue=redis:default
warn_at=100

app_dir="${INM_INSTALLATION_PATH:-./invoiceninja}"
php_bin="${INM_RUNTIME_PHP_BIN:-php}"
# Keep both operands within jq's exact integer range and Bash's signed range.
[[ "$warn_at" =~ ^[1-9][0-9]{0,14}$ ]] || exit 2
cd "$app_dir" || exit 2

# Keep Laravel's separate QueueBusy threshold high. The hook evaluates only
# pending work, whereas Artisan compares total size (including delayed jobs).
report=$("$php_bin" artisan queue:monitor "$queue" --json --max=2147483647 --no-interaction) || exit 2
pending=$(jq -ers --arg queue "$queue" '
    select(length == 1) | .[0] | select(type == "array" and length == 1)
    | .[0] | select(.connection + ":" + .queue == $queue)
    | .pending | select(type == "number" and . >= 0 and . == floor)
' <<< "$report") || exit 2
[[ "$pending" =~ ^(0|[1-9][0-9]{0,14})$ ]] || exit 2

printf '%s pending=%s warn_at=%s\n' "$queue" "$pending" "$warn_at"
if (( pending >= warn_at )); then
    exit 1
fi
