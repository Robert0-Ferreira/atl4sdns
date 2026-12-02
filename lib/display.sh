#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/display.sh
# Ajuda, planeta (templates com fallback), animação, header, configuração
# efetiva e resumos.
# =====================================================================

[[ -n "${_ATL4SDNS_DISPLAY:-}" ]] && return 0
_ATL4SDNS_DISPLAY=1

usage() {
    cat <<USAGE

${C_BOLD}ATL4SDNS v${ATL4SDNS_VERSION}${C_RESET} — Atlas DNS Recon Framework (módulo DNS da suíte ATL4S)
Responde: quais hosts existem? quais resolvem DNS? quais respondem HTTP?

${C_BOLD}Uso:${C_RESET}
    atl4sdns init NOME [-d dominio ...]       cria um projeto
    atl4sdns [NOME] [PERFIL] [opções]         varre (NOME = projeto no workspace)
    atl4sdns --project DIR [PERFIL] [opções]  varre o projeto em DIR
    (dentro de um projeto, com atl4s.project: basta  atl4sdns [PERFIL])
    atl4sdns history|export|verify ...        histórico, exportação e auditoria

${C_BOLD}Onde fica o projeto (prioridade):${C_RESET}
    1. --project DIR    2. --workspace DIR NOME    3. ATL4S_WORKSPACE
    4. WORKSPACE na configuração global            5. diretório atual
    (atl4s.project no diretório atual — ou acima — é detectado automaticamente)

${C_BOLD}Perfis:${C_RESET}
    light        subfinder + assetfinder + dnsx + httpx
    normal       (padrão) + amass passivo + dnsgen + alterx
    aggressive   + brute force DNS (shuffledns, wordlist 5k)
    deep         + wordlist 20k + coleta TLS

${C_BOLD}Alvos e escopo:${C_RESET}
    -d, --domain DOMINIO      domínio direto (repetível); ignora inputs/targets.txt
    -t, --targets ARQUIVO     arquivo de domínios (um por linha)
        --seeds ARQUIVO       hosts já conhecidos (revalidados e usados em permutações)
        (inputs/exclude.txt do projeto: hosts fora de escopo, nunca resolvidos)

${C_BOLD}Resultados e forense:${C_RESET}
        --preserve            modo forense: nada é removido/substituído, manifesto SHA256,
                              cadeia entre runs, arquivos somente leitura, auditoria
        --json --csv --html   exporta o inventário em reports/<id>/

${C_BOLD}Saída:${C_RESET}
    -v, --verbose             comandos, parâmetros, tempos e estatísticas intermediárias
    -q, --quiet               apenas progresso e resumo final
        --no-color  --no-animation

${C_BOLD}Ajuste fino (substitui os parâmetros do perfil):${C_RESET}
    --subfinder|--assetfinder|--amass|--dnsgen|--alterx|--shuffledns|--dnsx|--httpx "PARAMS"
    --timeout SEG    --jobs N (domínios em paralelo)    --sequential    --resolvers ARQ    --strict

${C_BOLD}Manutenção:${C_RESET}
    --check                   valida ferramentas, versões, conflitos (ex.: python-httpx)
    --install-deps [--only a,b] [--dry-run] [--yes] [--force]
    --update [--deps-only|--self-only]
    --update-resolvers        --show-config        --version        -h, --help

${C_BOLD}Exemplos:${C_RESET}
    atl4sdns init caixaresidencial -d caixaresidencial.com.br
    atl4sdns --project ./caixaresidencial deep --verbose
    atl4sdns --workspace ~/redteam caixaresidencial aggressive --html
    export ATL4S_WORKSPACE=~/redteam && atl4sdns caixaresidencial
    cd ~/redteam/caixaresidencial && atl4sdns --preserve --json --csv

${C_DIM}Use somente em alvos que você tem autorização para testar.${C_RESET}

USAGE
}

# ---------------------------------------------------------------- templates (planeta)
# find_template ARQUIVO — ATL4S_TEMPLATES, TEMPLATES_DIR, ~/.atl4s/templates,
# ~/.atl4sdns/templates, templates/ da instalação (compartilhável com ATL4SAPP)
find_template() {
    local d
    for d in "${ATL4S_TEMPLATES:-}" "${TEMPLATES_DIR:-}" "${HOME:-/root}/.atl4s/templates" "$USER_DIR/templates" "$ATL4S_HOME/templates"; do
        if [[ -n $d && -r $d/$1 ]]; then printf '%s/%s' "$d" "$1"; return 0; fi
    done
    return 1
}

strip_ansi() { sed -E $'s/\033\\[[0-9;]*[A-Za-z]//g'; }

# paint_planet — arte com escapes ANSI própria é respeitada; arte simples ganha cor
paint_planet() {
    local data
    data=$(cat)
    if [[ -z $C_GREEN ]]; then strip_ansi <<<"$data"; return 0; fi
    if [[ $data == *$'\033'* ]]; then printf '%s\n' "$data"; return 0; fi
    sed -E "s/[#%+]/${C_GREEN}&${C_RESET}/g; s/[.,]/${C_BLUE}&${C_RESET}/g; s/o/${C_CYAN}&${C_RESET}/g" <<<"$data"
}

# globo gerado (fallback quando não há templates): globe_frame INDICE RAIO
globe_frame() {
    awk -v i="$1" -v R="${2:-7}" '
    function land(lon, lat) {
        return (sin(2*lon + 1.0) * cos(2*lat) + 0.55 * sin(3*lon - 0.5) * sin(2*lat + 0.8) + 0.25 * cos(lon + lat)) > 0.52
    }
    BEGIN {
        rot = i * 0.27
        for (row = -R; row <= R; row++) {
            y = row / R; line = "   "
            for (col = -2*R; col <= 2*R; col++) {
                x = col / (2*R); r2 = x*x + y*y
                if (r2 > 1.0)  { line = line " "; continue }
                if (r2 > 0.90) { line = line "o"; continue }
                z = sqrt(1 - r2); lat = atan2(y, sqrt(1 - y*y)); lon = atan2(x, z) + rot
                if (land(lon, lat)) line = line (z > 0.70 ? "#" : (z > 0.40 ? "%" : "+"))
                else                line = line (z > 0.55 ? "." : ",")
            }
            print line
        }
    }'
}

# load_frames — preenche FRAMES[] (templates/planet-frames.txt ou gerado)
# Formato: quadros separados por uma linha contendo apenas %%FRAME%% (ou form-feed).
load_frames() {
    local f cur="" line i
    FRAMES=()
    if f=$(find_template planet-frames.txt) && [[ -s $f ]]; then
        while IFS= read -r line || [[ -n $line ]]; do
            if [[ $line == "%%FRAME%%" || $line == $'\f' ]]; then FRAMES+=("$cur"); cur=""
            else cur+="${cur:+$'\n'}$line"; fi
        done <"$f"
        [[ -n $cur ]] && FRAMES+=("$cur")
        if ((${#FRAMES[@]} >= 2)); then return 0; fi
    fi
    FRAMES=()
    for ((i = 0; i < 24; i++)); do FRAMES+=("$(globe_frame "$i" 7)"); done
}

# planeta estático: planet.txt, senão último quadro (templates), senão gerado
planet_static() {
    local f
    if f=$(find_template planet.txt) && [[ -s $f ]]; then cat "$f"; return 0; fi
    if ((${#FRAMES[@]})); then printf '%s\n' "${FRAMES[0]}"; return 0; fi
    globe_frame 3 7
}

print_planet() {
    ((QUIET)) && return 0
    [[ -t 1 ]] || return 0
    planet_static | paint_planet
}

play_animation() {
    local i n h w cols reps=1 total frame
    is_true "${ANIMATION:-true}" || return 0
    [[ ${NO_ANIM:-0} == 1 ]] && return 0
    [[ -t 1 ]] || return 0
    ((QUIET)) && return 0
    load_frames
    n=${#FRAMES[@]}
    h=$(printf '%s\n' "${FRAMES[0]}" | grep -c '')
    w=$(printf '%s\n' "${FRAMES[0]}" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
    cols=$(tput cols 2>/dev/null || echo 80)
    if ((w + 2 > cols || h + 3 > $(tput lines 2>/dev/null || echo 24))); then return 0; fi
    ((n < 16)) && reps=2
    total=$((n * reps))

    printf '\033[?25l'
    for ((i = 0; i < total; i++)); do
        frame=${FRAMES[$((i % n))]}
        printf '%s\n' "$frame" | paint_planet
        printf '   %sATL4SDNS%s · Atlas DNS Recon\n' "$C_BOLD" "$C_RESET"
        sleep "$(awk -v t="$total" 'BEGIN { printf "%.3f", 2.0 / t }')"
        if ((i < total - 1)); then printf '\033[%dA' $((h + 1)); fi
    done
    printf '\033[%dA\033[J\033[?25h' $((h + 1))
}

restore_terminal() { if [[ -t 1 ]]; then printf '\033[?25h'; fi; }

# ---------------------------------------------------------------- wordmark (marca ATL4S)
# Bloco ATL4S + escudo + tag do módulo. Cor do módulo via ATL4S_COLOR (DNS 39).
print_wordmark() {
    ((QUIET)) && return 0
    local c="" r=""
    [[ -n $C_BOLD ]] && { c=$'\033[38;5;'"${ATL4S_COLOR:-39}"'m'; r=$'\033[0m'; }
    printf '%b' "$c"
    cat <<'WM'
   █████╗ ████████╗██╗      ██╗  ██╗███████╗
  ██╔══██╗╚══██╔══╝██║      ██║  ██║██╔════╝
  ███████║   ██║   ██║      ███████║███████╗
  ██╔══██║   ██║   ██║      ╚════██║╚════██║
  ██║  ██║   ██║   ███████╗      ██║███████║
  ╚═╝  ╚═╝   ╚═╝   ╚══════╝      ╚═╝╚══════╝

               SECURITY SUITE

           ◉──────🛡──────◉

             A T L 4 S D N S
            DNS Recon Framework
WM
    printf '%b\n' "$r"
}

# ---------------------------------------------------------------- header / versão / config
print_header() {
    local t ver
    ((QUIET)) && return 0
    print_planet
    print_wordmark
    printf '\n%s%sATL4SDNS v%s%s — Atlas DNS Recon\n\n' "$C_BOLD" "$C_CYAN" "$ATL4SDNS_VERSION" "$C_RESET"
    printf 'Projeto : %s  %s(%s%s)%s\n' "$PROJECT_LABEL" "$C_DIM" "$PROJECT_ROOT" "$([[ $PROJECT_MODE == legacy ]] && echo ', modo legado')" "$C_RESET"
    printf 'Perfil  : %s\n' "$PERFIL"
    printf 'Alvos   : %s (%s)\n' "${#TARGETS[@]}" "$TARGETS_SRC"
    printf 'Run     : %s%s\n\n' "$EXEC_ID" "$([[ $PRESERVE == 1 ]] && echo '   [modo forense --preserve]')"
    printf 'Ferramentas carregadas:\n'
    for t in "${TOOLS[@]}"; do
        if tool_active "$t"; then
            ver=${TOOL_VER[$t]:-}
            printf -- '- %s%s\n' "$(tool_title "$t")" "${ver:+ $ver}"
        fi
    done
    for t in "${TOOLS[@]}"; do
        if tool_enabled_in_profile "$t" && ! tool_active "$t"; then
            printf -- '- %s%s (indisponível — ignorado)%s\n' "$C_YELLOW" "$(tool_title "$t")" "$C_RESET"
        fi
    done
    printf '\n'
    if ((VERBOSE)); then
        vlog "Log      : $LOG_FILE"
        vlog "Resolvers: $RESOLVERS_FILE ($(count_lines "$RESOLVERS_FILE"))"
        print_params | while IFS= read -r l; do vlog "$l"; done
    fi
}

print_params() {
    local t k
    printf 'Wordlist DNS: %s\n' "$WORDLIST_DNS"
    printf 'Paralelo    : tools=%s jobs=%s | threads dnsx/httpx: %s/%s | rate dns/http: %s/%s | timeout global: %ss\n' \
        "$PARALLEL" "$JOBS" "$THREADS_DNSX" "$THREADS_HTTPX" "$RATE_DNS" "$RATE_HTTP" "$TOOL_TIMEOUT"
    printf 'Permutações : limite=%s sementes<=%s | carry-forward=%s | bulk-resolve=%s(>=%s)\n' \
        "$PERMUTATION_LIMIT" "$PERMUTATION_SEEDS_MAX" "$CARRY_FORWARD" "$BULK_RESOLVE" "$BULK_RESOLVE_MIN"
    for t in "${TOOLS[@]}"; do
        k="ARGS_$t[*]"
        printf '%-12s params: %s\n' "$(tool_title "$t")" "${!k:-}"
    done
}

print_config() {
    local t k f
    printf '\n%sATL4SDNS — configuração efetiva%s (v%s)\n\n' "$C_BOLD" "$C_RESET" "$ATL4SDNS_VERSION"
    printf 'Projeto      : %s\n' "${PROJECT_ROOT:-(nenhum resolvido)}"
    printf 'Modo         : %s\n' "${PROJECT_MODE:-n/a}"
    printf 'Workspace    : %s (origem: %s)\n' "${WORKSPACE_BASE:-n/a}" "${WORKSPACE_SRC:-n/a}"
    printf 'Perfil       : %s\n' "$PERFIL"
    printf 'Instalação   : %s\n' "$ATL4S_HOME"
    printf 'Config usuário: %s\n' "$USER_DIR"
    printf 'Logs         : %s\n' "$LOG_DIR"
    printf 'Legado       : %s\n' "${LEGACY_ALVOS_DIR:-(desativado)}"
    printf 'Arquivos de configuração lidos (em ordem de precedência crescente):\n'
    for f in "${CONF_LOADED[@]}"; do printf '    %s\n' "$f"; done
    printf '\n'
    print_params
    printf '\n'
    for t in amass dnsgen alterx shuffledns; do
        k="${t^^}_ENABLED"
        printf '%-12s habilitado: %s\n' "$(tool_title "$t")" "${!k}"
    done
    printf '\n'
}

# ---------------------------------------------------------------- resumos
print_target_stats() { # alvo run_dir  (lido do summary.json)
    ((QUIET)) && return 0
    local s="$2/summary.json"
    printf '\n%s----------------------------------------%s\n' "$C_DIM" "$C_RESET"
    jq -r --arg out "$2" '
        "Alvo..........: \(.domain)   [\(.status)]",
        "Run...........: \(.run_id)",
        "Subdomínios...: \(.counts.subs)",
        "Candidatos....: \(.counts.candidates)",
        "Hosts DNS.....: \(.counts.valid)",
        "Hosts Web.....: \(.counts.alive)",
        "Novos (DNS)...: \(.new.valid)\(if .baseline then "   (baseline: \(.baseline))" else "   (primeiro run)" end)",
        "Removidos.....: \(.gone.valid)",
        "Duração.......: \(.duration_seconds)s",
        "Saída.........: \($out)"' "$s"
    printf '%s----------------------------------------%s\n\n' "$C_DIM" "$C_RESET"
}

# print_final_summary — 3 modos: caixa do projeto + tabela por domínio
print_final_summary() {
    local u_subs u_valid u_alive u_new r d line sub dns web nw st dur
    u_subs=$(count_lines_uniq "$EXEC_TMP/agg-subs")
    u_valid=$(count_lines_uniq "$EXEC_TMP/agg-valid")
    u_alive=$(count_lines_uniq "$EXEC_TMP/agg-alive")
    u_new=$(count_lines_uniq "$EXEC_TMP/agg-new-valid")
    local first=""
    [[ $(jq '.executions | length' "$PROJECT_ROOT/history/assets-history.json" 2>/dev/null || echo 0) -le 1 ]] && first=" (primeiro run)"

    printf '\n%s================================================%s\n\n' "$C_BOLD" "$C_RESET"
    printf '%sPROJETO: %s%s\n\n' "$C_BOLD" "$PROJECT_LABEL" "$C_RESET"
    printf 'Subdomínios encontrados: %s\n\n' "$u_subs"
    printf 'Hosts válidos DNS: %s\n\n' "$u_valid"
    printf 'Hosts Web ativos: %s\n\n' "$u_alive"
    printf 'Novos ativos desde o último run: %s%s\n\n' "$u_new" "$first"
    printf 'Tempo total: %s\n\n' "$(fmt_duration "$EXEC_DURATION")"
    printf '%s================================================%s\n\n' "$C_BOLD" "$C_RESET"

    if ((${#TARGETS[@]} > 1)); then
        printf '  %-34s %6s %6s %6s %6s  %-9s %s\n' DOMÍNIO SUBS DNS WEB NOVOS STATUS TEMPO
        for r in "$EXEC_TMP"/result.*; do
            [[ -f $r ]] || continue
            IFS='|' read -r d sub dns web nw _ st dur <"$r"
            printf '  %-34s %6s %6s %6s %6s  %-9s %s\n' "$d" "$sub" "$dns" "$web" "$nw" "$st" "$(fmt_duration "$dur")"
        done
        printf '\n'
    fi
    if ((DEGRADED_TOOLS > 0)); then warn "$DEGRADED_TOOLS ferramenta(s) indisponível(is) foram ignoradas."; fi
    if [[ $EXEC_STATUS != complete ]]; then warn "Status da execução: $EXEC_STATUS — veja tools.json de cada run e o log."; fi
    printf 'Resultados : %s/dns/<dominio>/latest/\n' "$PROJECT_ROOT"
    printf 'Inventário : %s/all-{subs,valid,alive}.txt\n' "$PROJECT_ROOT"
    printf 'Histórico  : %s/history/assets-history.json   (atl4sdns history)\n' "$PROJECT_ROOT"
    [[ -n ${REPORT_DIR:-} ]] && printf 'Relatórios : %s\n' "$REPORT_DIR"
    printf 'Log        : %s\n\n' "$LOG_FILE"
}

count_lines_uniq() {
    if [[ -s $1 ]]; then sort_u "$1" | grep -c '' || true; else echo 0; fi
}
