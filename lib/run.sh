#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/run.sh
# Orquestração: um run por alvo (isolado em subshell, pode rodar em paralelo
# com JOBS>1), finalização do projeto (latest, inventário, histórico,
# exportação, manifesto) e tratamento de interrupção.
# =====================================================================

[[ -n "${_ATL4SDNS_RUN:-}" ]] && return 0
_ATL4SDNS_RUN=1

declare -A RUN_DIR_OF=() RUN_ID_OF=()
T_IDX=1 T_TOTAL=1 WILDCARD_STATE="n/a"
FAILED_TOOLS=() LAUNCHED=()

# ---------------------------------------------------------------- um alvo
# scan_target DOMINIO IDX TOTAL — roda em subshell; comunica-se por arquivos.
scan_target() {
    TARGET=$1 T_IDX=$2 T_TOTAL=$3
    RUN_DIR=${RUN_DIR_OF[$TARGET]} RUN_ID=${RUN_ID_OF[$TARGET]}
    RAW_DIR="$RUN_DIR/raw" ERR_DIR="$RUN_DIR/logs"
    SUBS="$RUN_DIR/subs.txt" SEEDS="$RUN_DIR/seeds.txt" CANDIDATES="$RUN_DIR/candidates.txt"
    DNS_JSON="$RUN_DIR/dns.jsonl" DNS_DETAILS="$RUN_DIR/dns-details.txt" VALID="$RUN_DIR/valid.txt"
    ALIVE_JSON="$RUN_DIR/alive.jsonl" ALIVE="$RUN_DIR/alive.txt" ALIVE_URLS="$RUN_DIR/alive-urls.txt"
    FAILED_TOOLS=() WILDCARD_STATE="n/a"

    local t0 started n_subs n_cand n_valid n_alive status dur st failed_json k
    t0=$(now)
    started=$(iso_utc)
    : >"$RUN_DIR/tools.ndjson"
    find_baseline "$TARGET" "$RUN_ID"

    META=()
    META[RUN_ID]=$RUN_ID META[DOMAIN]=$TARGET META[PROFILE]=$PERFIL META[STATUS]=running
    META[STARTED]=$started META[ATL4SDNS_VERSION]=$ATL4SDNS_VERSION META[PRESERVE]=$PRESERVE
    META[BASELINE_DIR]=$BASELINE_DIR META[BASELINE_KIND]=${BASELINE_KIND:-none}
    META[HOST]=$(hostname 2>/dev/null || echo unknown) META[USER]=${USER:-$(id -un 2>/dev/null || echo unknown)}
    META[COMMAND]="atl4sdns $(fmt_cmd "${ORIG_ARGS[@]}")"
    if ((PRESERVE)) && [[ -n $BASELINE_DIR && -f $BASELINE_DIR/MANIFEST.sha256 ]]; then
        META[PREV_MANIFEST_SHA256]=$(sha256sum "$BASELINE_DIR/MANIFEST.sha256" | awk '{print $1}')
    fi
    meta_write "$RUN_DIR/run.meta"

    progress "$(ptag) iniciando${BASELINE_DIR:+ (baseline: $(basename "$BASELINE_DIR") — $BASELINE_KIND)}"

    stage_discovery
    build_seeds
    stage_permutations
    build_candidates
    stage_resolve
    # "subs" = todo host sabidamente existente (fontes ∪ resolvidos por permutação/brute)
    sort_u "$SUBS" "$VALID" >"$SUBS.tmp" && mv -f "$SUBS.tmp" "$SUBS"
    stage_http
    compute_diffs

    n_subs=$(count_lines "$SUBS")
    n_cand=$(count_lines "$CANDIDATES")
    n_valid=$(count_lines "$VALID")
    n_alive=$(count_lines "$ALIVE_URLS")
    dur=$(($(now) - t0))

    status=complete
    if ((${#FAILED_TOOLS[@]})); then status=partial; fi
    # dnsx é essencial: se falhou, o run não tem validade como inventário
    for k in "${FAILED_TOOLS[@]}"; do [[ $k == dnsx ]] && status=failed; done
    failed_json=$(printf '%s\n' "${FAILED_TOOLS[@]}" | jq -R . | jq -sc 'map(select(length>0))')

    jq -s '.' "$RUN_DIR/tools.ndjson" >"$RUN_DIR/tools.json" && rm -f "$RUN_DIR/tools.ndjson"
    jq -n --arg project "$PROJECT_LABEL" --arg domain "$TARGET" --arg run "$RUN_ID" --arg profile "$PERFIL" \
        --arg status "$status" --arg started "$started" --arg finished "$(iso_utc)" \
        --arg baseline "$(basename "${BASELINE_DIR:-}")" --arg bkind "${BASELINE_KIND:-none}" --arg wc "$WILDCARD_STATE" \
        --argjson dur "$dur" --argjson subs "$n_subs" --argjson cand "$n_cand" --argjson valid "$n_valid" --argjson alive "$n_alive" \
        --argjson nsubs "$(count_lines "$RUN_DIR/new-subs.txt")" --argjson nvalid "$(count_lines "$RUN_DIR/new-valid.txt")" \
        --argjson nalive "$(count_lines "$RUN_DIR/new-alive.txt")" \
        --argjson gsubs "$(count_lines "$RUN_DIR/gone-subs.txt")" --argjson gvalid "$(count_lines "$RUN_DIR/gone-valid.txt")" \
        --argjson galive "$(count_lines "$RUN_DIR/gone-alive.txt")" --argjson failed "$failed_json" '
        {project:$project, domain:$domain, run_id:$run, profile:$profile, status:$status,
         started:$started, finished:$finished, duration_seconds:$dur,
         baseline:(if $baseline == "" then null else $baseline end), baseline_kind:$bkind, wildcard_filter:$wc,
         counts:{subs:$subs, candidates:$cand, valid:$valid, alive:$alive},
         new:{subs:$nsubs, valid:$nvalid, alive:$nalive},
         gone:{subs:$gsubs, valid:$gvalid, alive:$galive},
         failed_tools:$failed}' >"$RUN_DIR/summary.json"
    cp -f "$RUN_DIR/summary.json" "$EXEC_TMP/domain.$T_IDX.json"
    cat "$RUN_DIR/new-subs.txt" >>"$EXEC_TMP/agg-new-subs"
    cat "$RUN_DIR/new-valid.txt" >>"$EXEC_TMP/agg-new-valid"
    cat "$RUN_DIR/new-alive.txt" >>"$EXEC_TMP/agg-new-alive"
    cat "$RUN_DIR/gone-valid.txt" >>"$EXEC_TMP/agg-gone-valid"
    cat "$RUN_DIR/subs.txt" >>"$EXEC_TMP/agg-subs"
    cat "$RUN_DIR/valid.txt" >>"$EXEC_TMP/agg-valid"
    cat "$RUN_DIR/alive-urls.txt" >>"$EXEC_TMP/agg-alive"

    META[STATUS]=$status META[FINISHED]=$(iso_utc) META[DURATION]=$dur
    META[SUBS]=$n_subs META[CANDIDATES]=$n_cand META[VALID]=$n_valid META[ALIVE]=$n_alive
    META[FAILED_TOOLS]="${FAILED_TOOLS[*]:-}"
    meta_write "$RUN_DIR/run.meta"

    # ruído: sem --preserve, descarta stderr vazio e arquivos de apoio vazios
    if ((!PRESERVE)); then find "$ERR_DIR" -type f -name '*.err' -empty -delete 2>/dev/null || true; fi

    log_info "target=$TARGET run=$RUN_ID status=$status subs=$n_subs cand=$n_cand dns=$n_valid web=$n_alive novos=$(count_lines "$RUN_DIR/new-valid.txt") dur=${dur}s falhas=${FAILED_TOOLS[*]:-nenhuma}"
    st=$(jq -r '"\(.counts.subs)|\(.counts.valid)|\(.counts.alive)|\(.new.valid)|\(.gone.valid)|\(.status)|\(.duration_seconds)"' "$RUN_DIR/summary.json")
    printf '%s|%s\n' "$TARGET" "$st" >"$EXEC_TMP/result.$T_IDX"
    print_target_stats "$TARGET" "$RUN_DIR"
}

# ---------------------------------------------------------------- execução completa
# run_all_targets — aloca runs, dispara jobs (até JOBS), espera
run_all_targets() {
    local i=0 t n=${#TARGETS[@]} running=0
    for t in "${TARGETS[@]}"; do
        make_run_dir "$t"
        RUN_DIR_OF[$t]=$RUN_DIR RUN_ID_OF[$t]=$RUN_ID
        META=()
        META[RUN_ID]=$RUN_ID META[DOMAIN]=$t META[STATUS]=pending META[STARTED]=$(iso_utc)
        meta_write "$RUN_DIR/run.meta"
    done
    : >"$EXEC_TMP/agg-new-subs" ; : >"$EXEC_TMP/agg-new-valid"; : >"$EXEC_TMP/agg-new-alive"
    : >"$EXEC_TMP/agg-gone-valid"; : >"$EXEC_TMP/agg-subs"; : >"$EXEC_TMP/agg-valid"; : >"$EXEC_TMP/agg-alive"

    for t in "${TARGETS[@]}"; do
        i=$((i + 1))
        while ((running >= JOBS)); do
            wait -n 2>/dev/null || true
            running=$((running - 1))
        done
        ( scan_target "$t" "$i" "$n" ) &
        JOB_PIDS+=("$!")
        running=$((running + 1))
    done
    wait 2>/dev/null || true
}

# ---------------------------------------------------------------- finalização do projeto
finalize_project() {
    local t rd st worst=complete line
    EXEC_DURATION=$(($(now) - START_TS))

    # lê o estado final de cada run
    for t in "${TARGETS[@]}"; do
        rd=${RUN_DIR_OF[$t]}
        st=$(meta_get "$rd/run.meta" STATUS)
        case $st in
            complete | partial) update_latest "$t" "${RUN_ID_OF[$t]}" ;;
        esac
        case $st in
            complete) ;;
            partial) [[ $worst == complete ]] && worst=partial ;;
            *) worst=failed; [[ $st == running || $st == pending ]] && mark_interrupted "$rd" ;;
        esac
    done
    EXEC_STATUS=$worst

    with_project_lock _finalize_locked
}

_finalize_locked() {
    consolidate_inventory
    update_first_seen
    update_history
}

mark_interrupted() {
    local rd=$1 st
    st=$(meta_get "$rd/run.meta" STATUS)
    if [[ $st == running || $st == pending ]]; then
        meta_load "$rd/run.meta"
        META[STATUS]=interrupted META[FINISHED]=$(iso_utc)
        meta_write "$rd/run.meta"
    fi
}

# Para --preserve: copia o log, gera manifestos, trava a escrita e audita.
seal_runs() {
    local t rd h
    for t in "${TARGETS[@]}"; do
        rd=${RUN_DIR_OF[$t]}
        [[ -d $rd ]] || continue
        [[ -f $LOG_FILE ]] && cp -f "$LOG_FILE" "$rd/run.log"
        h=$(write_manifest "$rd")
        audit_log "run=$t/${RUN_ID_OF[$t]} manifest_sha256=$h status=$(meta_get "$rd/run.meta" STATUS) cmd=atl4sdns $(fmt_cmd "${ORIG_ARGS[@]}")"
        chmod -R a-w "$rd" 2>/dev/null || true
    done
    if [[ -n ${REPORT_DIR:-} && -d $REPORT_DIR ]]; then
        (cd "$REPORT_DIR" && find . -type f ! -name MANIFEST.sha256 -print0 | LC_ALL=C sort -z | xargs -0 sha256sum >MANIFEST.sha256)
        audit_log "reports/$EXEC_ID manifest_sha256=$(sha256sum "$REPORT_DIR/MANIFEST.sha256" | awk '{print $1}')"
        chmod -R a-w "$REPORT_DIR" 2>/dev/null || true
    fi
}

# ---------------------------------------------------------------- sinais
on_signal() {
    local t
    trap '' INT TERM
    printf '\n' >&2
    warn "Interrompido por sinal ($1). Encerrando ferramentas filhas..."
    kill_tree $$ TERM
    sleep 2
    kill_tree $$ KILL
    for t in "${TARGETS[@]:-}"; do
        [[ -n $t && -n ${RUN_DIR_OF[$t]:-} ]] && mark_interrupted "${RUN_DIR_OF[$t]}"
    done
    restore_terminal
    exit 130
}
