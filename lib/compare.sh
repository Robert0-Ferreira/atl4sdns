#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/compare.sh
# Diffs entre runs, inventário global, histórico, first-seen,
# manifesto SHA256 (modo forense) e verificação posterior.
# =====================================================================

[[ -n "${_ATL4SDNS_COMPARE:-}" ]] && return 0
_ATL4SDNS_COMPARE=1

# compute_diffs — run atual × baseline (imediatamente anterior completo)
# new-*.txt  = existe agora e não existia   |   gone-*.txt = existia e sumiu
compute_diffs() {
    local kind cur prev
    for kind in subs valid alive; do
        case $kind in alive) cur=$ALIVE_URLS ;; *) cur=$RUN_DIR/$kind.txt ;; esac
        prev=$(baseline_file "$kind")
        [[ -f $cur ]] || : >"$cur"
        LC_ALL=C comm -13 --nocheck-order "$prev" "$cur" >"$RUN_DIR/new-$kind.txt" || true
        if [[ -n $BASELINE_DIR ]]; then
            LC_ALL=C comm -23 --nocheck-order "$prev" "$cur" >"$RUN_DIR/gone-$kind.txt" || true
        else
            : >"$RUN_DIR/gone-$kind.txt"
        fi
    done
    rm -f "$RUN_DIR/.baseline-alive"
}

# ---------------------------------------------------------------- inventário global
# Une o "latest" de cada domínio do projeto (estado atual conhecido).
snapshot_before() { # em --preserve, guarda a versão anterior de cada arquivo derivado
    local snap="$PROJECT_ROOT/history/snapshots/$EXEC_ID" f any=0
    for f in all-subs.txt all-valid.txt all-alive.txt all-alive-details.txt \
        history/assets-history.json history/first-seen.tsv; do
        if [[ -f $PROJECT_ROOT/$f ]]; then
            mkdir -p "$snap/$(dirname "$f")"
            cp -p "$PROJECT_ROOT/$f" "$snap/$f"
            any=1
        fi
    done
    ((any)) && chmod -R a-w "$snap" 2>/dev/null || true
}

consolidate_inventory() {
    local d rd
    local -a subs=() valid=() alive=() details=() noweb=() tlsnew=()
    if ((PRESERVE)); then snapshot_before; fi
    for d in "$PROJECT_ROOT"/dns/*/latest; do
        [[ -L $d ]] || continue
        rd=$(canon "$d")
        assert_inside "$rd"
        [[ -f $rd/subs.txt ]] && subs+=("$rd/subs.txt")
        [[ -f $rd/valid.txt ]] && valid+=("$rd/valid.txt")
        [[ -f $rd/alive-urls.txt ]] && alive+=("$rd/alive-urls.txt")
        [[ -f $rd/alive.txt ]] && details+=("$rd/alive.txt")
        [[ -s $rd/noweb-details.txt ]] && noweb+=("$rd/noweb-details.txt")
        [[ -s $rd/tls-new.txt ]] && tlsnew+=("$rd/tls-new.txt")
    done
    if ((${#noweb[@]})); then sort_u "${noweb[@]}" | atomic_write "$PROJECT_ROOT/all-noweb.txt"; else : | atomic_write "$PROJECT_ROOT/all-noweb.txt"; fi
    if ((${#tlsnew[@]})); then sort_u "${tlsnew[@]}" | atomic_write "$PROJECT_ROOT/all-tls-new.txt"; else : | atomic_write "$PROJECT_ROOT/all-tls-new.txt"; fi
    for kind in subs valid alive; do
        local -n _arr="$kind"
        local out="$PROJECT_ROOT/all-$kind.txt"
        if ((${#_arr[@]})); then sort_u "${_arr[@]}" | atomic_write "$out"; else : | atomic_write "$out"; fi
        unset -n _arr
    done
    if ((${#details[@]})); then sort_u "${details[@]}" | atomic_write "$PROJECT_ROOT/all-alive-details.txt"
    else : | atomic_write "$PROJECT_ROOT/all-alive-details.txt"; fi
}

# first-seen.tsv: host <TAB> primeiro_run <TAB> último_run (hosts válidos)
update_first_seen() {
    local f="$PROJECT_ROOT/history/first-seen.tsv"
    mkdir -p "$PROJECT_ROOT/history"
    [[ -f $f ]] || printf '# host\tfirst_seen\tlast_seen\n' >"$f"
    awk -F'\t' -v id="$EXEC_ID" '
        FNR == NR { if ($0 !~ /^#/ && NF >= 3) { first[$1] = $2; last[$1] = $3 } next }
        { if (!($1 in first)) first[$1] = id; last[$1] = id }
        END { for (h in first) printf "%s\t%s\t%s\n", h, first[h], last[h] }
    ' "$f" "$PROJECT_ROOT/all-valid.txt" | LC_ALL=C sort | { printf '# host\tfirst_seen\tlast_seen\n'; cat; } | atomic_write "$f"
}

# ---------------------------------------------------------------- histórico
# Adiciona uma execução a history/assets-history.json (com delta vs. execução anterior).
update_history() {
    local hist="$PROJECT_ROOT/history/assets-history.json" domains t_subs t_valid t_alive n_subs n_valid n_alive g_valid
    mkdir -p "$PROJECT_ROOT/history"
    if [[ ! -s $hist ]]; then
        jq -n --arg p "$PROJECT_LABEL" '{schema:1, project:$p, executions:[]}' | atomic_write "$hist"
    fi
    domains=$(jq -s '.' "$EXEC_TMP"/domain.*.json 2>/dev/null || echo '[]')
    t_subs=$(count_lines "$PROJECT_ROOT/all-subs.txt")
    t_valid=$(count_lines "$PROJECT_ROOT/all-valid.txt")
    t_alive=$(count_lines "$PROJECT_ROOT/all-alive.txt")
    n_subs=$(cat "$EXEC_TMP/agg-new-subs" 2>/dev/null | sort_u | grep -c '' || true)
    n_valid=$(cat "$EXEC_TMP/agg-new-valid" 2>/dev/null | sort_u | grep -c '' || true)
    n_alive=$(cat "$EXEC_TMP/agg-new-alive" 2>/dev/null | sort_u | grep -c '' || true)
    g_valid=$(cat "$EXEC_TMP/agg-gone-valid" 2>/dev/null | sort_u | grep -c '' || true)

    jq --arg id "$EXEC_ID" --arg started "$EXEC_STARTED_ISO" --arg finished "$(iso_utc)" \
        --arg profile "$PERFIL" --arg status "$EXEC_STATUS" --argjson dur "$EXEC_DURATION" \
        --argjson domains "$domains" \
        --argjson ts "$t_subs" --argjson tv "$t_valid" --argjson ta "$t_alive" \
        --argjson ns "${n_subs:-0}" --argjson nv "${n_valid:-0}" --argjson na "${n_alive:-0}" --argjson gv "${g_valid:-0}" '
        (.executions | last) as $p
        | .executions += [{
            id: $id, started: $started, finished: $finished, profile: $profile, status: $status,
            duration_seconds: $dur, domains: $domains,
            totals: {subs: $ts, valid: $tv, alive: $ta},
            new: {subs: $ns, valid: $nv, alive: $na},
            gone: {valid: $gv},
            delta: (if $p then {subs: ($ts - $p.totals.subs), valid: ($tv - $p.totals.valid), alive: ($ta - $p.totals.alive)} else null end)
          }]
        | .updated = $finished' "$hist" | atomic_write "$hist"
}

cmd_history() {
    local hist="$PROJECT_ROOT/history/assets-history.json"
    [[ -s $hist ]] || { echo "Sem histórico em $PROJECT_ROOT (rode uma varredura primeiro)."; return 0; }
    printf '\n%sHistórico — projeto %s%s\n\n' "$C_BOLD" "$PROJECT_LABEL" "$C_RESET"
    jq -r '.executions | to_entries[] |
        "Run \(.key + 1)  \(.value.id)  [\(.value.profile), \(.value.status)]  \(.value.duration_seconds)s\n"
        + "  \(.value.totals.valid) hosts válidos · \(.value.totals.subs) subdomínios · \(.value.totals.alive) web ativos\n"
        + (if .value.delta then
            "  \(if .value.delta.valid >= 0 then "+" else "" end)\(.value.delta.valid) hosts (líquido) · +\(.value.new.valid) novos · -\(.value.gone.valid // 0) removidos\n"
           else "  (primeiro run — sem comparação)\n" end)' "$hist"
}

# ---------------------------------------------------------------- manifesto SHA256 / auditoria
# write_manifest RUN_DIR — hash de todos os arquivos + encadeamento com o run anterior
write_manifest() {
    local rd=$1
    (
        cd "$rd" || exit 1
        find . -type f ! -name MANIFEST.sha256 -print0 | LC_ALL=C sort -z | xargs -0 sha256sum >MANIFEST.sha256
    )
    sha256sum "$rd/MANIFEST.sha256" | awk '{print $1}'
}

audit_log() { # linha de auditoria append-only
    mkdir -p "$PROJECT_ROOT/history"
    printf '%s\t%s\t%s\n' "$(iso_utc)" "$EXEC_ID" "$*" >>"$PROJECT_ROOT/history/audit.log"
}

# cmd_verify RUN_DIR — audita um run: integridade + elo com o run anterior
cmd_verify() {
    local rd=${1:-} bad=0 prev_rec prev_dir prev_now
    [[ -n $rd ]] || die "Uso: atl4sdns verify CAMINHO_DO_RUN   (ex.: dns/exemplo.com/latest)" 2
    rd=$(canon "$rd")
    [[ -d $rd ]] || die "Diretório não existe: $rd"
    [[ -f $rd/MANIFEST.sha256 ]] || die "Sem MANIFEST.sha256 em $rd (o run foi feito sem --preserve)."

    printf '\n%sVerificando%s %s\n' "$C_BOLD" "$C_RESET" "$rd"
    if (cd "$rd" && sha256sum --quiet -c MANIFEST.sha256 2>&1); then
        printf '  %s[ OK ]%s integridade: todos os %s arquivos conferem\n' "$C_GREEN" "$C_RESET" "$(count_lines "$rd/MANIFEST.sha256")"
    else
        printf '  %s[FALHA]%s integridade: arquivos alterados/ausentes (veja acima)\n' "$C_RED" "$C_RESET"
        bad=1
    fi
    # arquivos novos que não estão no manifesto
    local extra
    extra=$(cd "$rd" && find . -type f ! -name MANIFEST.sha256 | LC_ALL=C sort | sed 's|^\./||' | while IFS= read -r f; do grep -qF -- "  ./$f" MANIFEST.sha256 || echo "$f"; done)
    if [[ -n $extra ]]; then printf '  %s[FALHA]%s arquivos fora do manifesto:\n' "$C_RED" "$C_RESET"; sed 's/^/         /' <<<"$extra"; bad=1; fi

    prev_rec=$(meta_get "$rd/run.meta" PREV_MANIFEST_SHA256)
    prev_dir=$(meta_get "$rd/run.meta" BASELINE_DIR)
    if [[ -n $prev_rec && -n $prev_dir && -f $prev_dir/MANIFEST.sha256 ]]; then
        prev_now=$(sha256sum "$prev_dir/MANIFEST.sha256" | awk '{print $1}')
        if [[ $prev_now == "$prev_rec" ]]; then printf '  %s[ OK ]%s cadeia: o run anterior (%s) não foi alterado\n' "$C_GREEN" "$C_RESET" "$(basename "$prev_dir")"
        else printf '  %s[FALHA]%s cadeia: o manifesto do run anterior mudou desde este run\n' "$C_RED" "$C_RESET"; bad=1; fi
    elif [[ -n $prev_rec ]]; then
        printf '  %s[ -- ]%s cadeia: run anterior registrado (%s…) mas não encontrado para conferir\n' "$C_YELLOW" "$C_RESET" "${prev_rec:0:12}"
    else
        printf '  %s[ -- ]%s cadeia: sem run anterior com manifesto (primeiro run preservado)\n' "$C_DIM" "$C_RESET"
    fi
    printf '\n'
    return "$bad"
}
