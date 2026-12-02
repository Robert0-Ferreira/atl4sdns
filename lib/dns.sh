#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/dns.sh
# Estágios DNS: descoberta, sementes, permutações, candidatos e resolução.
# Contexto por alvo (definido em lib/run.sh):
#   TARGET RUN_DIR RAW_DIR ERR_DIR SUBS SEEDS CANDIDATES DNS_JSON DNS_DETAILS VALID
# Resiliência: nenhuma falha de ferramenta aborta o run; tudo é registrado em
# tools.ndjson / run.meta e o pipeline segue com o que existir.
# =====================================================================

[[ -n "${_ATL4SDNS_DNS:-}" ]] && return 0
_ATL4SDNS_DNS=1

ptag() { printf '[%s/%s] %s' "${T_IDX:-1}" "${T_TOTAL:-1}" "${TARGET:-}"; }

# record_tool ROTULO STATUS RC SEGUNDOS CONTAGEM [MOTIVO]  -> tools.ndjson
record_tool() {
    local label=$1 st=$2 rc=$3 secs=$4 count=$5 reason=${6:-} cmd=""
    [[ -r $ERR_DIR/$label.cmd ]] && cmd=$(<"$ERR_DIR/$label.cmd")
    jq -nc --arg tool "$label" --arg status "$st" --argjson rc "$rc" --argjson seconds "$secs" \
        --argjson count "$count" --arg cmd "$cmd" --arg reason "$reason" \
        '{tool:$tool,status:$status,rc:$rc,seconds:$seconds,count:$count,command:$cmd,reason:$reason}' \
        >>"$RUN_DIR/tools.ndjson"
}

# skip_tool TOOL MOTIVO
skip_tool() {
    vlog "$(ptag): $(tool_title "$1") ignorado — $2"
    : >>"$RUN_DIR/tools.ndjson"
    record_tool "$1" skipped 0 0 0 "$2"
}

skip_reason() {
    if ! tool_enabled_in_profile "$1"; then printf 'desativada no perfil %s' "$PERFIL"
    elif [[ -n ${DISABLED[$1]:-} || ${TOOL_STATE[$1]:-} != ok ]]; then printf 'indisponível (%s)' "${TOOL_STATE[$1]:-ausente}"
    else printf 'desativada'; fi
}

# finish_stage ROTULO ARQUIVO [yes|no]  — lê rc/tempo, normaliza (escopo+exclusões), conta, registra
finish_stage() {
    local label=$1 out=$2 norm=${3:-yes} rc=1 secs=0 count st=ok title l
    title=$(tool_title "${label%%-*}")
    if [[ -r $ERR_DIR/$label.rc ]]; then rc=$(<"$ERR_DIR/$label.rc"); fi
    if [[ -r $ERR_DIR/$label.time ]]; then secs=$(<"$ERR_DIR/$label.time"); fi

    if [[ $norm == yes && -s $out ]]; then normalize_scope "$out"; fi
    count=$(count_lines "$out")

    case $rc in
        0)
            if [[ -e $ERR_DIR/$label.limited ]]; then
                st=limited
                warn "$(ptag): $title atingiu PERMUTATION_LIMIT ($PERMUTATION_LIMIT) — geração interrompida"
            fi
            vlog "$(ptag): $title concluído — $count hosts em $(fmt_duration "$secs")" ;;
        124 | 137)
            st=timeout
            warn "$(ptag): $title excedeu o timeout (${secs}s) — mantidos resultados parciais ($count)"
            FAILED_TOOLS+=("$label") ;;
        *)
            st=failed
            warn "$(ptag): $title falhou (rc=$rc) — veja $ERR_DIR/$label.err"
            FAILED_TOOLS+=("$label")
            if [[ -s $ERR_DIR/$label.err ]]; then
                while IFS= read -r l; do _log_file ERR "[$label] $l"; done < <(tail -n 20 "$ERR_DIR/$label.err")
            fi ;;
    esac
    record_tool "$label" "$st" "$rc" "$secs" "$count"
}

# ---------------------------------------------------------------- Fase 1 — descoberta
stage_discovery() {
    local -a a=()
    local names="" l t
    BG_PIDS=() BG_LABELS=() BG_STARTS=() LAUNCHED=()

    for t in subfinder assetfinder amass shuffledns; do
        if tool_active "$t"; then names+="$t "; else skip_tool "$t" "$(skip_reason "$t")"; fi
    done
    progress "$(ptag) Descoberta: ${names% }"

    if tool_active subfinder; then
        a=(-d "$TARGET")
        if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a subfinder -duc; fi
        if [[ -f $PROJECT_ROOT/config/subfinder-provider.yaml ]]; then add_flag a subfinder -pc "$PROJECT_ROOT/config/subfinder-provider.yaml"; fi
        run_bg subfinder exec_tool subfinder "$RAW_DIR/subfinder.txt" "${TOOL_BIN[subfinder]}" "${a[@]}" "${ARGS_subfinder[@]}"
        LAUNCHED+=(subfinder)
    fi

    if tool_active assetfinder; then
        # flags ANTES do domínio (o pacote flag do Go ignora flags após argumentos)
        run_bg assetfinder exec_tool assetfinder "$RAW_DIR/assetfinder.txt" "${TOOL_BIN[assetfinder]}" --subs-only "${ARGS_assetfinder[@]}" "$TARGET"
        LAUNCHED+=(assetfinder)
    fi

    if tool_active amass; then
        a=(enum -d "$TARGET")
        add_flag a amass -nocolor
        if [[ ${#ARGS_amass[@]} -eq 0 ]]; then add_flag a amass -passive; fi
        if [[ -f $PROJECT_ROOT/config/amass.yaml ]]; then a+=(-config "$PROJECT_ROOT/config/amass.yaml"); fi
        run_bg amass exec_tool amass "$RAW_DIR/amass.txt" "${TOOL_BIN[amass]}" "${a[@]}" "${ARGS_amass[@]}"
        LAUNCHED+=(amass)
    fi

    if tool_active shuffledns; then
        a=(-d "$TARGET" -w "$WORDLIST_DNS" -r "$RESOLVERS_FILE" -silent)
        add_flag a shuffledns -mode bruteforce
        if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a shuffledns -duc; fi
        run_bg shuffledns exec_tool shuffledns "$RAW_DIR/shuffledns.txt" "${TOOL_BIN[shuffledns]}" "${a[@]}" "${ARGS_shuffledns[@]}"
        LAUNCHED+=(shuffledns)
    fi

    wait_bg
    for l in "${LAUNCHED[@]}"; do finish_stage "$l" "$RAW_DIR/$l.txt"; done

    { printf '%s\n' "$TARGET"; for l in "${LAUNCHED[@]}"; do cat "$RAW_DIR/$l.txt"; done; } \
        | normalize_hosts "$TARGET" | apply_exclusions | sort_u >"$SUBS"
    vlog "$(ptag): subdomínios únicos após descoberta: $(count_lines "$SUBS")"
}

# ---------------------------------------------------------------- sementes (carry-forward + inputs/seeds.txt)
build_seeds() {
    : >"$SEEDS"
    {
        if is_true "$CARRY_FORWARD" && [[ -n $BASELINE_DIR && -s $BASELINE_DIR/valid.txt ]]; then cat "$BASELINE_DIR/valid.txt"; fi
        if [[ -n ${CLI_OVR[SEEDS_FILE]:-} && -r ${CLI_OVR[SEEDS_FILE]} ]]; then cat "${CLI_OVR[SEEDS_FILE]}"
        elif [[ -r $PROJECT_ROOT/inputs/seeds.txt ]]; then cat "$PROJECT_ROOT/inputs/seeds.txt"; fi
    } | normalize_hosts "$TARGET" | apply_exclusions | sort_u >"$SEEDS"
    vlog "$(ptag): sementes (hosts conhecidos a revalidar): $(count_lines "$SEEDS")"
}

# ---------------------------------------------------------------- Fase 2 — permutações
resolve_corp_wordlist() {
    local f
    for f in "$CORP_ENV_WORDLIST" "$PROJECT_ROOT/config/corp-env.txt" "$USER_DIR/wordlists/corp-env.txt" "$ATL4S_HOME/wordlists/corp-env.txt"; do
        if [[ -n $f && -r $f ]]; then printf '%s' "$f"; return 0; fi
    done
    return 1
}

stage_permutations() {
    local -a a=()
    local seeds="$RAW_DIR/perm-seeds.txt" wl l n
    BG_PIDS=() BG_LABELS=() BG_STARTS=() LAUNCHED=()
    for l in dnsgen alterx; do
        tool_active "$l" || skip_tool "$l" "$(skip_reason "$l")"
    done
    if ! tool_active dnsgen && ! tool_active alterx; then return 0; fi

    # sementes de permutação: poucas labels primeiro, limitadas (memória do dnsgen)
    sort_u "$SUBS" "$SEEDS" \
        | awk '{ n = gsub(/\./, ".", $0); print n "\t" $0 }' \
        | LC_ALL=C sort -n -s -k1,1 | cut -f2- \
        | { if ((PERMUTATION_SEEDS_MAX > 0)); then head -n "$PERMUTATION_SEEDS_MAX"; else cat; fi; } >"$seeds" || true
    n=$(count_lines "$seeds")
    progress "$(ptag) Permutações ($n sementes)"

    if tool_active dnsgen; then
        run_bg dnsgen exec_tool_limited dnsgen "$RAW_DIR/dnsgen.txt" "$PERMUTATION_LIMIT" \
            "${TOOL_BIN[dnsgen]}" "${ARGS_dnsgen[@]}" "$seeds"
        LAUNCHED+=(dnsgen)
    fi
    if tool_active alterx; then
        a=(-l "$seeds")
        if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a alterx -duc; fi
        if wl=$(resolve_corp_wordlist); then add_flag a alterx -pp "word=$wl"; vlog "$(ptag): AlterX usando $wl"; fi
        run_bg alterx exec_tool_limited alterx "$RAW_DIR/alterx.txt" "$PERMUTATION_LIMIT" \
            "${TOOL_BIN[alterx]}" "${a[@]}" "${ARGS_alterx[@]}"
        LAUNCHED+=(alterx)
    fi
    wait_bg
    for l in "${LAUNCHED[@]}"; do finish_stage "$l" "$RAW_DIR/$l.txt"; done
}

build_candidates() {
    local -a files=("$SUBS" "$SEEDS")
    local f
    for f in dnsgen alterx; do
        if [[ -s $RAW_DIR/$f.txt ]]; then files+=("$RAW_DIR/$f.txt"); fi
    done
    sort_u "${files[@]}" >"$CANDIDATES"
    vlog "$(ptag): candidatos consolidados: $(count_lines "$CANDIDATES")"
}

# ---------------------------------------------------------------- Fase 3 — resolução
bulk_resolve_wanted() {
    local n=$1
    tool_active shuffledns || return 1
    [[ ${TOOL_STATE[massdns]} == ok && -s $RESOLVERS_FILE ]] || return 1
    has_flag shuffledns -mode || return 1
    case $BULK_RESOLVE in
        true) return 0 ;;
        false) return 1 ;;
        *) ((n >= BULK_RESOLVE_MIN)) ;;
    esac
}

stage_resolve() {
    local input=$CANDIDATES n rc
    local -a a=()
    n=$(count_lines "$CANDIDATES")
    progress "$(ptag) DNS ($n candidatos)"

    if ((n == 0)); then : >"$DNS_JSON"; : >"$DNS_DETAILS"; : >"$VALID"; skip_tool dnsx "sem candidatos"; return 0; fi

    # (a) pré-filtro em massa com massdns (via shuffledns) quando há muitos candidatos
    if bulk_resolve_wanted "$n"; then
        progress "$(ptag) Resolução em massa (shuffledns/massdns) — $n candidatos"
        a=(-d "$TARGET" -list "$CANDIDATES" -r "$RESOLVERS_FILE" -mode resolve -silent)
        if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a shuffledns -duc; fi
        exec_tool shuffledns-resolve "$RAW_DIR/bulk-resolved.txt" "${TOOL_BIN[shuffledns]}" "${a[@]}"
        rc=1
        [[ -r $ERR_DIR/shuffledns-resolve.rc ]] && rc=$(<"$ERR_DIR/shuffledns-resolve.rc")
        finish_stage shuffledns-resolve "$RAW_DIR/bulk-resolved.txt"
        if [[ $rc == 0 && -s $RAW_DIR/bulk-resolved.txt ]]; then
            input=$RAW_DIR/bulk-resolved.txt
            vlog "$(ptag): pré-filtro reduziu $n -> $(count_lines "$input") candidatos"
        else
            warn "$(ptag): resolução em massa falhou — usando dnsx em todos os candidatos"
        fi
    fi

    # (b) dnsx — registros completos
    a=(-l "$input")
    if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a dnsx -duc; fi
    add_flag a dnsx -nc
    add_flag a dnsx -json
    if [[ -s $RESOLVERS_FILE ]]; then add_flag a dnsx -r "$RESOLVERS_FILE"; fi
    if ((THREADS_DNSX > 0)); then add_flag a dnsx -t "$THREADS_DNSX"; fi
    if ((RATE_DNS > 0)); then add_flag a dnsx -rl "$RATE_DNS"; fi
    exec_tool dnsx "$DNS_JSON" "${TOOL_BIN[dnsx]}" "${a[@]}" "${ARGS_dnsx[@]}"
    finish_stage dnsx "$DNS_JSON" no
    derive_dns_outputs

    # (c) filtro de wildcard em passada dedicada (não mistura com as flags de resposta)
    wildcard_filter
    vlog "$(ptag): hosts com resolução DNS: $(count_lines "$VALID")"
}

# DNS_JSON (jsonl ou texto) -> VALID, DNS_DETAILS
derive_dns_outputs() {
    : >"$VALID"
    : >"$DNS_DETAILS"
    [[ -s $DNS_JSON ]] || return 0
    if head -c1 "$DNS_JSON" | grep -q '{'; then
        jq -Rr 'fromjson? | select(type=="object") | select((.status_code // "NOERROR") == "NOERROR") | .host // empty' "$DNS_JSON" 2>/dev/null \
            | normalize_hosts "$TARGET" | apply_exclusions | sort_u >"$VALID" || true
        jq -Rr 'fromjson? | select(type=="object") | select((.status_code // "NOERROR") == "NOERROR")
            | [.host]
              + (if ((.a // [])|length) > 0 then ["[A:" + (.a|join(",")) + "]"] else [] end)
              + (if ((.aaaa // [])|length) > 0 then ["[AAAA:" + (.aaaa|join(",")) + "]"] else [] end)
              + (if ((.cname // [])|length) > 0 then ["[CNAME:" + (.cname|join(",")) + "]"] else [] end)
              + (if ((.ns // [])|length) > 0 then ["[NS:" + (.ns|join(",")) + "]"] else [] end)
            | join(" ")' "$DNS_JSON" >"$DNS_DETAILS" 2>/dev/null || true
    else
        cp -f "$DNS_JSON" "$DNS_DETAILS"
        awk '{ print $1 }' "$DNS_JSON" | normalize_hosts "$TARGET" | apply_exclusions | sort_u >"$VALID"
    fi
}

wildcard_filter() {
    is_true "$DNSX_WILDCARD_FILTER" || return 0
    [[ -s $VALID ]] || return 0
    local a=() rc=1 before after out="$RAW_DIR/wildcard-filtered.txt"
    before=$(count_lines "$VALID")
    a=(-l "$VALID" -wd "$TARGET" -silent)
    if is_true "$PD_DISABLE_UPDATE_CHECK"; then add_flag a dnsx -duc; fi
    add_flag a dnsx -nc
    if [[ -s $RESOLVERS_FILE ]]; then add_flag a dnsx -r "$RESOLVERS_FILE"; fi
    if ! has_flag dnsx -wd; then vlog "$(ptag): dnsx sem -wd — filtro de wildcard ignorado"; WILDCARD_STATE=unsupported; return 0; fi

    exec_tool dnsx-wd "$out" "${TOOL_BIN[dnsx]}" "${a[@]}"
    [[ -r $ERR_DIR/dnsx-wd.rc ]] && rc=$(<"$ERR_DIR/dnsx-wd.rc")
    finish_stage dnsx-wd "$out"
    after=$(count_lines "$out")
    if [[ $rc != 0 ]]; then
        warn "$(ptag): filtro de wildcard falhou — mantendo hosts sem filtro"; WILDCARD_STATE=failed
    elif ((after == 0)); then
        warn "$(ptag): o filtro de wildcard removeu TODOS os $before hosts (ou falhou em silêncio) — mantendo sem filtro"; WILDCARD_STATE=kept-unfiltered
    else
        cp -f "$VALID" "$RUN_DIR/valid-unfiltered.txt"
        comm -23 "$VALID" "$out" >"$RUN_DIR/wildcard-removed.txt" || true
        cp -f "$out" "$VALID"
        WILDCARD_STATE=applied
        vlog "$(ptag): wildcard removeu $((before - after)) hosts"
    fi
}
