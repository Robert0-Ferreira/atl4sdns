#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/export.sh
# Exportação do inventário do projeto (último run de cada domínio):
#   --json  assets.json      --csv  assets.csv      --html  report.html
# Saída em reports/<id>/ (+ reports/latest). Dados vindos da internet
# (títulos, hosts) são tratados como NÃO CONFIÁVEIS: o CSV neutraliza
# injeção de fórmulas e o HTML só usa textContent.
# =====================================================================

[[ -n "${_ATL4SDNS_EXPORT:-}" ]] && return 0
_ATL4SDNS_EXPORT=1

# build_assets_ndjson ARQUIVO_SAIDA
build_assets_ndjson() {
    local out=$1 d rd domain run dns web f
    : >"$out"
    for d in "$PROJECT_ROOT"/dns/*/latest; do
        [[ -L $d ]] || continue
        rd=$(canon "$d")
        assert_inside "$rd"
        domain=$(basename "$(dirname "$d")")
        run=$(basename "$rd")
        dns=/dev/null web=/dev/null
        if [[ -s $rd/dns.jsonl ]] && head -c1 "$rd/dns.jsonl" | grep -q '{'; then
            dns="$TMP_DIR/dns.$domain.json"; jq -Rc 'fromjson? | select(type=="object")' "$rd/dns.jsonl" >"$dns" 2>/dev/null || dns=/dev/null
        fi
        if [[ -s $rd/alive.jsonl ]] && head -c1 "$rd/alive.jsonl" | grep -q '{'; then
            web="$TMP_DIR/web.$domain.json"; jq -Rc 'fromjson? | select(type=="object")' "$rd/alive.jsonl" >"$web" 2>/dev/null || web=/dev/null
        fi
        for f in valid.txt new-valid.txt new-alive.txt; do [[ -f $rd/$f ]] || : >"$TMP_DIR/empty.$f"; done
        jq -nc --arg domain "$domain" --arg run "$run" \
            --rawfile valid "$rd/valid.txt" \
            --rawfile newv "$( [[ -f $rd/new-valid.txt ]] && echo "$rd/new-valid.txt" || echo "$TMP_DIR/empty.new-valid.txt")" \
            --rawfile newa "$( [[ -f $rd/new-alive.txt ]] && echo "$rd/new-alive.txt" || echo "$TMP_DIR/empty.new-alive.txt")" \
            --slurpfile dns "$dns" --slurpfile web "$web" '
            def lines: split("\n") | map(select(length > 0));
            def set: reduce .[] as $x ({}; .[$x] = true);
            ($newv | lines | set) as $nv
            | ($newa | lines | set) as $na
            | (reduce $dns[] as $r ({}; .[$r.host] = $r)) as $dm
            | (reduce $web[] as $r ({}; .[($r.input // ($r.url | sub("^[a-z]+://"; "") | sub("[/:].*$"; "")))] = $r)) as $wm
            | ($valid | lines)[] as $h
            | {host: $h, domain: $domain, run_id: $run,
               dns: {a: ($dm[$h].a // []), aaaa: ($dm[$h].aaaa // []), cname: ($dm[$h].cname // []), ns: ($dm[$h].ns // [])},
               web: (if $wm[$h] then
                        {alive: true, url: ($wm[$h].url // null), final_url: ($wm[$h].final_url // null),
                         status: ($wm[$h].status_code // null), title: ($wm[$h].title // null),
                         tech: ($wm[$h].tech // []), server: ($wm[$h].webserver // null), cdn: ($wm[$h].cdn_name // null)}
                     else {alive: false} end),
               new: {valid: ($nv[$h] // false),
                     alive: (if $wm[$h] then ($na[($wm[$h].url // "" | sub("/+$"; ""))] // false) else false end)}}' >>"$out"
    done
}

# build_assets_json ID ARQUIVO  -> {meta, assets[]}
build_assets_json() {
    local id=$1 out=$2 nd="$TMP_DIR/assets.ndjson" fs="$PROJECT_ROOT/history/first-seen.tsv"
    build_assets_ndjson "$nd"
    [[ -f $fs ]] || : >"$TMP_DIR/first-seen.empty"
    jq -s --arg project "$PROJECT_LABEL" --arg id "$id" --arg gen "$(iso_utc)" --arg ver "$ATL4SDNS_VERSION" \
        --rawfile fs "$( [[ -f $fs ]] && echo "$fs" || echo "$TMP_DIR/first-seen.empty")" '
        ($fs | split("\n") | map(select(length > 0 and (startswith("#") | not)) | split("\t"))
            | map({key: .[0], value: {first_seen: .[1], last_seen: .[2]}}) | from_entries) as $seen
        | {schema: 1,
           meta: {project: $project, export_id: $id, generated: $gen, atl4sdns: $ver,
                  totals: {hosts: length, alive: (map(select(.web.alive)) | length),
                           new_valid: (map(select(.new.valid)) | length), new_alive: (map(select(.new.alive)) | length)}},
           assets: (map(. + {first_seen: ($seen[.host].first_seen // null), last_seen: ($seen[.host].last_seen // null)})
                    | sort_by(.domain, .host))}' "$nd" >"$out"
}

export_csv() { # assets.json -> csv
    jq -r '
        def safe: if type == "string" and test("^[=+@\\t\\r-]") then "\u0027" + . else . end;
        ["host","domain","resolves","ips","cname","alive","url","status","title","tech","server","cdn","new_valid","new_alive","first_seen","last_seen","run_id"],
        (.assets[] | [ .host, .domain, true,
            ((.dns.a + .dns.aaaa) | join(" ")), (.dns.cname | join(" ")),
            .web.alive, (.web.url // ""), (.web.status // ""), (.web.title // ""),
            ((.web.tech // []) | join(" ")), (.web.server // ""), (.web.cdn // ""),
            .new.valid, .new.alive, (.first_seen // ""), (.last_seen // ""), .run_id ]
          | map(safe))
        | @csv' "$1"
}

export_html() { # assets.json -> html autocontido
    local tpl line
    tpl=$(find_template report.html) || { warn "templates/report.html não encontrado — HTML não gerado"; return 1; }
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line == *__ATL4S_DATA__* ]]; then
            # '</' vira '<\/' (válido em JSON) para impedir fechar o <script>
            printf '%s' "${line%%__ATL4S_DATA__*}"
            sed 's|</|<\\/|g' "$1"
            printf '%s\n' "${line#*__ATL4S_DATA__}"
        else
            printf '%s\n' "$line"
        fi
    done <"$tpl"
}

# do_export ID — gera os formatos pedidos em reports/<id>/
do_export() {
    local id=$1 dir="$PROJECT_ROOT/reports/$1" f json
    ((${#EXPORT_FORMATS[@]})) || return 0
    mkdir -p "$dir"
    assert_inside "$dir"
    json="$dir/assets.json"
    build_assets_json "$id" "$json"
    for f in "${EXPORT_FORMATS[@]}"; do
        case $f in
            json) ;;
            csv) export_csv "$json" >"$dir/assets.csv" ;;
            html) export_html "$json" >"$dir/report.html" || true ;;
        esac
    done
    [[ " ${EXPORT_FORMATS[*]} " == *" json "* ]] || rm -f "$json"
    if [[ -n ${EXEC_TMP:-} && -f $PROJECT_ROOT/history/assets-history.json ]]; then
        jq --arg id "$id" '.executions | map(select(.id == $id)) | last // empty' "$PROJECT_ROOT/history/assets-history.json" >"$dir/summary.json" 2>/dev/null || true
        [[ -s $dir/summary.json ]] || rm -f "$dir/summary.json"
    fi
    # reports/latest (só symlink; nunca sobrescreve diretório real)
    if [[ ! -e $PROJECT_ROOT/reports/latest || -L $PROJECT_ROOT/reports/latest ]]; then
        ln -sfn "$id" "$PROJECT_ROOT/reports/.latest.$$" && mv -Tf "$PROJECT_ROOT/reports/.latest.$$" "$PROJECT_ROOT/reports/latest"
    fi
    REPORT_DIR=$dir
    info "Exportado em: $dir ($(printf '%s ' "${EXPORT_FORMATS[@]}"))"
}

# cmd_export — subcomando: exporta o inventário atual sem varrer
cmd_export() {
    local id
    mk_tmp
    ((${#EXPORT_FORMATS[@]})) || EXPORT_FORMATS=(json csv html)
    id="export_$(stamp_id)"
    do_export "$id"
}
