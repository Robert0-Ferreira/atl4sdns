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
    if is_true "$PROBE_TLS_NAMES"; then add_flag a httpx -tls-grab; fi
    add_flag a httpx -json
    exec_tool httpx "$ALIVE_JSON" "${TOOL_BIN[httpx]}" "${a[@]}" "${ARGS_httpx[@]}"
    finish_stage httpx "$ALIVE_JSON" no
    derive_alive_outputs
    stage_noweb
    derive_tls_names
    vlog "$(ptag): endpoints web ativos: $(count_lines "$ALIVE_URLS")"
}

# hosts que resolvem DNS mas não responderam HTTP/HTTPS: 2ª chance em portas alternativas e relatório
stage_noweb() {
    local nw="$RUN_DIR/noweb.txt" ah="$RUN_DIR/.alive-hosts" ports=${PROBE_NOWEB_PORTS//[[:space:]]/} out="$RAW_DIR/httpx-noweb.jsonl"
    local -a a=()
    : >"$nw"; : >"$RUN_DIR/noweb-details.txt"
    [[ -s $VALID ]] || return 0
    _noweb_calc() {
        sed -E 's#^[A-Za-z]+://##; s#[:/].*$##' "$ALIVE_URLS" | tr 'A-Z' 'a-z' | sort_u >"$ah"
        LC_ALL=C comm -23 <(sort_u "$VALID") "$ah" >"$nw"
    }
    _noweb_calc
    if [[ -s $nw && -n $ports && $ports =~ ^[0-9]+(,[0-9]+)*$ ]] && tool_active httpx; then
        progress "$(ptag) HTTPX 2ª chance ($(count_lines "$nw") hosts sem web, portas $ports)"
        a=(-l "$nw")
        if ((THREADS_HTTPX > 0)); then add_flag a httpx -threads "$THREADS_HTTPX"; fi
        if ((RATE_HTTP > 0)); then add_flag a httpx -rl "$RATE_HTTP"; fi
        if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a httpx -duc; fi
        add_flag a httpx -nc
        add_flag a httpx -nf
        add_flag a httpx -ports "$ports"
        add_flag a httpx -json
        if [[ " ${a[*]} " == *" -ports "* ]]; then
            exec_tool httpx-noweb "$out" "${TOOL_BIN[httpx]}" "${a[@]}"
            if [[ -s $out ]]; then
                cat -- "$out" >>"$ALIVE_JSON"
                derive_alive_outputs
                _noweb_calc
                vlog "$(ptag): 2ª chance achou web em portas alternativas — sem web agora: $(count_lines "$nw")"
            fi
        fi
    fi
    if [[ -s $nw ]]; then
        LC_ALL=C awk 'FILENAME == ARGV[1] { n[$1]=1; next } ($1 in n)' "$nw" "$DNS_DETAILS" >"$RUN_DIR/noweb-details.txt" 2>/dev/null
        [[ -s $RUN_DIR/noweb-details.txt ]] || cp -- "$nw" "$RUN_DIR/noweb-details.txt"
    fi
    rm -f -- "$ah"
}

# nomes do certificado TLS (SAN/CN) do domínio-alvo: tls-names.txt e tls-new.txt (ainda não em subs.txt)
derive_tls_names() {
    local tn="$RUN_DIR/tls-names.txt" tnew="$RUN_DIR/tls-new.txt"
    : >"$tn"; : >"$tnew"
    is_true "$PROBE_TLS_NAMES" || return 0
    [[ -s $ALIVE_JSON ]] && head -c1 "$ALIVE_JSON" | grep -q '{' || return 0
    jq -Rr 'fromjson? | select(type=="object") | (.tls // empty) | ((.subject_an // []) + [(.subject_cn // empty)]) | .[]' "$ALIVE_JSON" 2>/dev/null \
        | normalize_hosts "$TARGET" >"$tn" || true
    [[ -s $tn ]] || return 0
    LC_ALL=C comm -23 "$tn" <(sort_u "$SUBS" "$VALID" 2>/dev/null) >"$tnew" || true
    vlog "$(ptag): nomes em certificados TLS: $(count_lines "$tn") (novos: $(count_lines "$tnew"))"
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
