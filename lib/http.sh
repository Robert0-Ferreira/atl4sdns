#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/http.sh
# Estágio HTTP: sonda os hosts válidos com httpx (ProjectDiscovery).
# Saídas: alive.jsonl (bruto), alive.txt (legível, estável), alive-urls.txt
# (um endpoint por linha, ordenado — base dos diffs e do inventário).
# =====================================================================

[[ -n "${_ATL4SDNS_HTTP:-}" ]] && return 0
_ATL4SDNS_HTTP=1

stage_http() {
    local -a a=()
    : >"$ALIVE" ; : >"$ALIVE_JSON" ; : >"$ALIVE_URLS"
    if ! tool_active httpx; then skip_tool httpx "$(skip_reason httpx)"; return 0; fi
    if [[ ! -s $VALID ]]; then
        vlog "$(ptag): sem hosts válidos — httpx ignorado"
        skip_tool httpx "sem hosts válidos"
        return 0
    fi
    progress "$(ptag) HTTPX ($(count_lines "$VALID") hosts)"

    a=(-l "$VALID")
    if ((THREADS_HTTPX > 0)); then add_flag a httpx -threads "$THREADS_HTTPX"; fi
    if ((RATE_HTTP > 0)); then add_flag a httpx -rl "$RATE_HTTP"; fi
    if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a httpx -duc; fi
    add_flag a httpx -nc
    if is_true "$PROBE_BOTH_SCHEMES"; then add_flag a httpx -nf; fi   # HTTP e HTTPS listados separadamente (sem fallback)
    add_flag a httpx -json
    exec_tool httpx "$ALIVE_JSON" "${TOOL_BIN[httpx]}" "${a[@]}" "${ARGS_httpx[@]}"
    finish_stage httpx "$ALIVE_JSON" no
    derive_alive_outputs
    vlog "$(ptag): endpoints web ativos: $(count_lines "$ALIVE_URLS")"
}

# ALIVE_JSON (jsonl ou texto) -> ALIVE, ALIVE_URLS
derive_alive_outputs() {
    [[ -s $ALIVE_JSON ]] || return 0
    if head -c1 "$ALIVE_JSON" | grep -q '{'; then
        jq -Rr 'fromjson? | select(type=="object")
            | [ (.url // .input // empty),
                ("[" + ((.status_code // "-") | tostring) + "]"),
                (if ((.title // "") != "") then "[" + (.title | gsub("[\\r\\n\\t]+"; " ")) + "]" else empty end),
                (if ((.tech // []) | length) > 0 then "[" + (.tech | join(",")) + "]" else empty end),
                (if ((.webserver // "") != "") then "[" + .webserver + "]" else empty end) ]
            | join(" ")' "$ALIVE_JSON" 2>/dev/null | LC_ALL=C sort -u >"$ALIVE" || true
        jq -Rr 'fromjson? | select(type=="object") | (.url // empty) | sub("/+$"; "")' "$ALIVE_JSON" 2>/dev/null \
            | sort_u >"$ALIVE_URLS" || true
    else
        # saída em texto (versão antiga ou -json sobrescrito): primeira coluna = URL
        sed -E 's/\x1b\[[0-9;]*m//g' "$ALIVE_JSON" | LC_ALL=C sort -u >"$ALIVE"
        awk '{ sub(/\/+$/, "", $1); print $1 }' "$ALIVE" | sort_u >"$ALIVE_URLS"
    fi
}
