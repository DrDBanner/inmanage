#!/usr/bin/env bash

# Prevent double sourcing
[[ -n ${__HOOKS_HELPER_LOADED:-} ]] && return
__HOOKS_HELPER_LOADED=1

# ---------------------------------------------------------------------
# resolve_hooks_dir()
# Resolve the hooks directory path (absolute).
# Consumes: env: INM_HOOK_DIR, INM_CONFIG_ROOT, INM_PATH_BASE_DIR; cwd.
# Computes: absolute hooks directory.
# Returns: prints hooks directory to stdout.
# ---------------------------------------------------------------------
resolve_hooks_dir() {
    local hooks_dir="${INM_HOOK_DIR:-${INM_CONFIG_ROOT%/}/hooks}"
    if [[ "$hooks_dir" != /* ]]; then
        if [[ -n "${INM_PATH_BASE_DIR:-}" ]]; then
            hooks_dir="${INM_PATH_BASE_DIR%/}/${hooks_dir#/}"
        else
            hooks_dir="$(pwd)/${hooks_dir#/}"
        fi
    fi
    printf "%s" "$hooks_dir"
}

# ---------------------------------------------------------------------
# hook_notify_bool()
# Normalize a truthy/falsey value for hook notifications.
# Consumes: args: value; deps: notify_bool (optional).
# Computes: boolean decision.
# Returns: 0 for true, 1 for false.
# ---------------------------------------------------------------------
hook_notify_bool() {
    local val="${1:-}"
    notify_bool "$val"
    return $?
}

# ---------------------------------------------------------------------
# hook_notify_enabled()
# Check whether hook notifications are enabled.
# Consumes: env: INM_NOTIFY_HOOKS_ENABLE.
# Computes: boolean decision.
# Returns: 0 if enabled, 1 otherwise.
# ---------------------------------------------------------------------
hook_notify_enabled() {
    hook_notify_bool "${INM_NOTIFY_HOOKS_ENABLE:-true}"
}

# ---------------------------------------------------------------------
# hook_notify_success_enabled()
# Check whether hook success notifications are enabled.
# Consumes: env: INM_NOTIFY_HOOKS_SUCCESS_ENABLE.
# Computes: boolean decision.
# Returns: 0 if enabled, 1 otherwise.
# ---------------------------------------------------------------------
hook_notify_success_enabled() {
    hook_notify_bool "${INM_NOTIFY_HOOKS_SUCCESS_ENABLE:-false}"
}

# ---------------------------------------------------------------------
# hook_notify_failure_enabled()
# Check whether hook failure notifications are enabled.
# Consumes: env: INM_NOTIFY_HOOKS_FAILURE_ENABLE.
# Computes: boolean decision.
# Returns: 0 if enabled, 1 otherwise.
# ---------------------------------------------------------------------
hook_notify_failure_enabled() {
    hook_notify_bool "${INM_NOTIFY_HOOKS_FAILURE_ENABLE:-true}"
}

# ---------------------------------------------------------------------
# hook_notify_emit()
# Emit a hook notification via the notify subsystem.
# Consumes: args: level, title, details; deps: notify_emit_event.
# Computes: notification dispatch when enabled.
# Returns: 0 when no action or on success.
# ---------------------------------------------------------------------
hook_notify_emit() {
    local level="$1"
    local title="$2"
    local details="${3:-}"
    if ! hook_notify_enabled; then
        return 0
    fi
    notify_emit_event "$level" "$title" "$details"
}

# ---------------------------------------------------------------------
# run_hook()
# Execute a hook script for the given event.
# Consumes: args: event; env: INM_HOOK_* / INM_HOOK_DIR / INM_HOOK_STRICT_ENABLE / DRY_RUN.
# Computes: resolves hook path and executes it.
# Returns: hook exit code (pre-* aborts), 0 on non-strict post-* failure.
# ---------------------------------------------------------------------
run_hook() {
    local event="$1"
    if [[ -z "$event" ]]; then
        log err "[HOOK] Missing hook event name."
        return 1
    fi

    if [[ "${DRY_RUN:-false}" == true ]]; then
        log info "[DRY-RUN] Skipping hook: $event"
        return 0
    fi

    local event_key="${event^^}"
    event_key="${event_key//-/_}"
    local env_var="INM_HOOK_${event_key}_PATHS"
    local hook_path="${!env_var:-}"
    local from_env=false

    if [[ -n "$hook_path" ]]; then
        from_env=true
    else
        local hooks_dir
        hooks_dir="$(resolve_hooks_dir)"
        hook_path="${hooks_dir%/}/${event}"
    fi

    if [[ ! -e "$hook_path" ]]; then
        if [[ "$from_env" == true ]]; then
            log err "[HOOK] Configured hook not found: $hook_path"
            return 1
        fi
        log debug "[HOOK] No hook configured for $event."
        return 0
    fi
    if [[ -d "$hook_path" ]]; then
        log err "[HOOK] Hook path is a directory: $hook_path"
        return 1
    fi
    if [[ ! -r "$hook_path" ]]; then
        log err "[HOOK] Hook not readable: $hook_path"
        return 1
    fi

    export INM_HOOK_EVENT="$event"
    export INM_HOOK_STAGE="${event%%-*}"
    export INM_HOOK_NAME="${event#*-}"
    export INM_HOOK_SCRIPT="$hook_path"

    log info "[HOOK] Running $event: $hook_path"

    local rc=0
    if [[ -x "$hook_path" ]]; then
        "$hook_path"
        rc=$?
    else
        bash "$hook_path"
        rc=$?
    fi

    if [[ "$rc" -ne 0 ]]; then
        local strict="${INM_HOOK_STRICT_ENABLE:-false}"
        local fail_on_error=false
        if [[ "$event" == pre-* ]]; then
            fail_on_error=true
        fi
        if [[ "$strict" == "true" ]]; then
            fail_on_error=true
        fi
        if hook_notify_failure_enabled; then
            local fail_level="WARN"
            if [[ "$fail_on_error" == true ]]; then
                fail_level="ERR"
            fi
            local fail_details
            fail_details=$(printf "Hook: %s\nExit code: %s" "$hook_path" "$rc")
            hook_notify_emit "$fail_level" "Hook failed: ${event}" "$fail_details"
        fi
        if [[ "$fail_on_error" == true ]]; then
            log err "[HOOK] Hook failed ($event) with exit code $rc."
            return "$rc"
        fi
        log warn "[HOOK] Hook failed ($event) with exit code $rc; continuing."
        return 0
    fi

    if hook_notify_success_enabled; then
        local ok_details
        ok_details=$(printf "Hook: %s" "$hook_path")
        hook_notify_emit "OK" "Hook succeeded: ${event}" "$ok_details"
    fi
    log ok "[HOOK] Completed: $event"
    return 0
}

# Health hooks report through the preflight summary, including heartbeat.
health_hooks_emit_preflight() {
    local dir script name runner rc status
    dir="$(resolve_hooks_dir)/health.d"
    if (( EUID == 0 )); then
        add_result ERR CUSTOM "Run health hooks as the application user"
        return
    fi
    # Resolve directory symlinks before checking the update boundary.
    if [[ -d "$dir" ]]; then
        dir="$(cd -P -- "$dir" && pwd -P)" || {
            add_result ERR CUSTOM "Cannot access health hook directory"
            return
        }
        if [[ "$dir/" == "${SCRIPT_DIR%/}/"* ]]; then
            add_result ERR CUSTOM "Keep health hooks outside the INmanage installation"
            return
        fi
    fi
    runner="$(type -P timeout || type -P gtimeout)" || {
        add_result ERR CUSTOM "Health hooks require timeout or gtimeout"
        return
    }
    local found=false hook
    for script in "$dir"/*.sh; do
        [[ -e "$script" || -L "$script" ]] || continue
        found=true
        name="${script##*/}"
        if [[ ! "$name" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*\.sh$ ]]; then
            if [[ "$all_hooks" == true ]]; then
                add_result ERR CUSTOM "Invalid health hook filename"
            fi
            continue
        fi
        hook="${name%.sh}"
        [[ "$all_hooks" == true || -n "${hook_include[$hook]:-}" ]] || continue
        unset 'hook_include[$hook]'
        [[ -z "${hook_exclude[$hook]:-}" ]] || continue
        if [[ "$name" == queue.sh && "${INM_HEALTH_QUEUE_ENABLE:-}" == false ]]; then
            add_result INFO CUSTOM "Queue hook disabled"
            continue
        fi
        if [[ ! -f "$script" || ! -x "$script" || -L "$script" ]]; then
            add_result ERR CUSTOM "$name must be a regular executable file"
            continue
        fi
        if [[ "${DRY_RUN:-false}" == true ]]; then
            add_result INFO CUSTOM "Dry run: would run $name"
            continue
        fi
        rc=0
        INM_INSTALLATION_PATH="${INM_INSTALLATION_PATH:-}" INM_RUNTIME_PHP_BIN="${INM_RUNTIME_PHP_BIN:-}" \
        INM_HOOK_STAGE=health INM_HOOK_NAME="${name%.sh}" \
            INM_HOOK_EVENT="health-${name%.sh}" INM_HOOK_SCRIPT="$script" \
            "$runner" -k 2 10 "$script" </dev/null >/dev/null 2>&1 || rc=$?
        case "$rc" in
            0) status=OK ;;
            1) status=WARN ;;
            124|137) status=ERR; name="$name timed out or killed" ;;
            *) status=ERR ;;
        esac
        add_result "$status" CUSTOM "$name (exit $rc)"
    done
    for hook in "${!hook_include[@]}"; do
        [[ -z "${hook_exclude[$hook]:-}" ]] || continue
        add_result ERR CUSTOM "Missing health hook: $hook.sh"
    done
    if [[ "$all_hooks" == true && "$found" == false ]]; then
        add_result ERR CUSTOM "No health hooks found in $dir"
    fi
}

# Provision only explicitly requested templates. Publish complete files without
# overwriting operator edits, including when two deployments overlap.
provision_health_templates() {
    local requested="$1" dir name target tmp runner rc=0
    [[ -n "$requested" ]] || return 0
    if [[ "$requested" != queue ]]; then
        log err "[PROV] Unknown health template: $requested (available: queue)"
        return 1
    fi
    if [[ "${DRY_RUN:-false}" == true ]]; then
        log info "[DRY-RUN] Would provision health template: $requested"
        return 0
    fi
    dir="$(resolve_hooks_dir)/health.d"
    mkdir -p "$dir" || return 1
    dir="$(cd -P -- "$dir" && pwd -P)" || return 1
    if [[ "$dir/" == "${SCRIPT_DIR%/}/"* ]]; then
        log err "[PROV] Keep health hooks outside the INmanage installation"
        return 1
    fi
    name="$requested.sh"
    target="$dir/$name"
    if [[ -n "${2:-}" && ( -e "$target" || -L "$target" ) ]]; then
        return 1
    fi
    if [[ ! -e "$target" && ! -L "$target" ]]; then
        tmp="$(mktemp "$dir/.health.XXXXXX")" || return 1
        if ! sed "s/^queue=redis:default$/queue=${2:-redis:default}/" "$SCRIPT_DIR/templates/$name" >"$tmp" ||
            ! chmod 750 "$tmp"; then
            rm -f "$tmp"
            return 1
        fi
        if [[ -n "${2:-}" ]]; then
            runner="$(type -P timeout || type -P gtimeout)" || {
                rm -f "$tmp"
                return 1
            }
            INM_INSTALLATION_PATH="$INM_INSTALLATION_PATH" INM_RUNTIME_PHP_BIN="${INM_RUNTIME_PHP_BIN:-php}" \
                "$runner" -k 2 10 "$tmp" </dev/null >/dev/null 2>&1 || rc=$?
            if [[ "$rc" != 0 && "$rc" != 1 ]]; then
                rm -f "$tmp"
                return 1
            fi
        fi
        if ! ln "$tmp" "$target" 2>/dev/null && [[ -n "${2:-}" ]]; then
            rm -f "$tmp"
            return 1
        fi
        rm -f "$tmp"
    fi
    if [[ ! -f "$target" || ! -x "$target" || -L "$target" ]]; then
        log err "[PROV] Expected an executable health hook at $target"
        return 1
    fi
    log info "[PROV] Health hook ready: $target"
}

# Probe the shipped template before enabling it on a fresh install. Never
# execute or adopt a pre-existing, operator-managed hook during setup.
enable_fresh_queue_hook() {
    local app_env="$1" connection queue target
    [[ "${INM_HEALTH_QUEUE_ENABLE:-}" != false ]] || return 0
    [[ -f "$app_env" ]] || return 0
    connection="$(read_env_value_safe "$app_env" QUEUE_CONNECTION)" || return 1
    case "$connection" in
        redis) queue="$(read_env_value_safe "$app_env" REDIS_QUEUE)" || return 1 ;;
        database) queue=default ;;
        *) return 0 ;;
    esac
    queue="${queue:-default}"
    [[ "$queue" =~ ^[a-zA-Z0-9_.-]+$ ]] || return 1
    target="$(resolve_hooks_dir)/health.d/queue.sh"
    [[ ! -e "$target" && ! -L "$target" ]] || return 0
    (( EUID != 0 )) || return 1
    provision_health_templates queue "$connection:$queue" || return 1
    env_set cli INM_HEALTH_QUEUE_ENABLE=true || return 1
    log info "[INSTALL] Enabled queue health check for $connection:$queue"
}
