#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/helpers.sh
# Cores, logging, tempo, validação, tokenização/sanitização de parâmetros,
# execução de ferramentas SEM shell/eval, controle de processos,
# normalização de hosts e escopo.
# =====================================================================

[[ -n "${_ATL4SDNS_HELPERS:-}" ]] && return 0
_ATL4SDNS_HELPERS=1

declare -i VERBOSE="${VERBOSE:-0}" QUIET="${QUIET:-0}"
LOG_FILE="" TMP_DIR="" ERR_DIR=""
BG_PIDS=() BG_LABELS=() BG_STARTS=()

# Parâmetros já tokenizados/validados por ferramenta (preenchidos por sanitize_params)
declare -a ARGS_subfinder=() ARGS_assetfinder=() ARGS_amass=() ARGS_dnsgen=()
declare -a ARGS_alterx=() ARGS_shuffledns=() ARGS_dnsx=() ARGS_httpx=()

declare -A TOOL_TITLE=(
    [subfinder]="Subfinder" [assetfinder]="Assetfinder" [amass]="Amass"
    [dnsgen]="DNSGen" [alterx]="AlterX" [shuffledns]="ShuffleDNS"
    [dnsx]="DNSX" [httpx]="HTTPX" [massdns]="MassDNS" [jq]="jq" [curl]="curl"
)
tool_title() { printf '%s' "${TOOL_TITLE[$1]:-$1}"; }

# ---------------------------------------------------------------- cores
C_RESET="" C_BOLD="" C_DIM="" C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_CYAN=""
init_colors() {
    C_RESET="" C_BOLD="" C_DIM="" C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_CYAN=""
    if [[ -t 1 && -z "${NO_COLOR:-}" && "${USE_COLOR:-true}" == true && "${TERM:-dumb}" != dumb ]]; then
        C_RESET=$'\033[0m' C_BOLD=$'\033[1m' C_DIM=$'\033[2m'
        C_RED=$'\033[31m' C_GREEN=$'\033[32m' C_YELLOW=$'\033[33m'
        C_BLUE=$'\033[34m' C_CYAN=$'\033[36m'
    fi
}

# ---------------------------------------------------------------- utilitários
is_true()  { case "${1,,}" in true | yes | on | 1) return 0 ;; *) return 1 ;; esac; }
is_uint()  { [[ ${1:-} =~ ^[0-9]+$ ]]; }
now()      { date +%s; }
stamp_id() { date +%Y-%m-%d_%H-%M-%S; }
iso_utc()  { date -u +%Y-%m-%dT%H:%M:%SZ; }
fmt_cmd()  { local s; s=$(printf '%q ' "$@"); printf '%s' "${s% }"; }
canon()    { realpath -m -- "$1" 2>/dev/null || readlink -f -- "$1"; }
sort_u()   { LC_ALL=C sort -u -S "${SORT_BUFFER:-256M}" ${TMP_DIR:+-T "$TMP_DIR"} "$@"; }

fmt_duration() {
    local s=${1:-0}
    if ((s >= 3600)); then printf '%dh%02dm%02ds' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
    elif ((s >= 60)); then printf '%dm%02ds' $((s / 60)) $((s % 60))
    else printf '%ds' "$s"
    fi
}

count_lines() {
    if [[ -s ${1:-} ]]; then grep -c '' "$1" || true; else echo 0; fi
}

# ver_ge A B  -> 0 se A >= B (comparação de versões)
ver_ge() {
    [[ -n ${1:-} && -n ${2:-} ]] || return 1
    [[ $(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1) == "$2" ]]
}

validate_project_name() { [[ ${1:-} =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ && $1 != *..* ]]; }
validate_domain() { [[ ${1:-} =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]]; }

# atomic_write DEST  (stdin -> DEST via arquivo temporário no mesmo diretório)
atomic_write() {
    local dest=$1 tmp
    tmp=$(mktemp "$dest.XXXXXX")
    if cat >"$tmp"; then mv -f "$tmp" "$dest"; else rm -f "$tmp"; return 1; fi
}

mk_tmp() {
    TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/atl4sdns.XXXXXX")
    chmod 700 "$TMP_DIR"
}
cleanup_tmp() { if [[ -n $TMP_DIR && -d $TMP_DIR ]]; then rm -rf "$TMP_DIR"; fi; }

# ---------------------------------------------------------------- logging
log_init() {
    mkdir -p "$LOG_DIR"
    chmod 700 "$LOG_DIR" 2>/dev/null || true
    LOG_FILE="$LOG_DIR/$(date +%Y-%m-%d-%H-%M-%S).log"
    if [[ -e $LOG_FILE ]]; then LOG_FILE="$LOG_DIR/$(date +%Y-%m-%d-%H-%M-%S)-$$.log"; fi
    : >>"$LOG_FILE"
    chmod 600 "$LOG_FILE" 2>/dev/null || true
    ln -sfn "$(basename "$LOG_FILE")" "$LOG_DIR/latest.log" 2>/dev/null || true
}

_log_file() {
    if [[ -n $LOG_FILE ]]; then
        printf '%s [%s] %s\n' "$(date '+%F %T')" "$1" "$2" >>"$LOG_FILE" || true
    fi
}
log_info() { _log_file INF "$*"; }
info() { _log_file INF "$*"; if ((!QUIET)); then printf '%s[INF]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; fi; }
warn() { _log_file WRN "$*"; printf '%s[AVISO]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()  { _log_file ERR "$*"; printf '%s[ERRO]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
vlog() { _log_file VRB "$*"; if ((VERBOSE)); then printf '%s[VRB]%s %s\n' "$C_BLUE" "$C_RESET" "$*"; fi; }
progress() { _log_file PRG "$*"; printf '%s[%s]%s %s\n' "$C_CYAN" "$(date +%H:%M:%S)" "$C_RESET" "$*"; }
die() { err "$1"; exit "${2:-1}"; }

# ---------------------------------------------------------------- parâmetros
# tokenize ARRAY "string"  — divide respeitando aspas simples/duplas.
# Nunca passa por shell: sem expansão de $, `, glob ou ~.
tokenize() {
    local -n _tk_out=$1
    local s=${2:-} i c cur="" q="" has=0 n
    n=${#s}
    _tk_out=()
    for ((i = 0; i < n; i++)); do
        c=${s:i:1}
        if [[ -n $q ]]; then
            if [[ $c == "$q" ]]; then q=""; else cur+=$c; fi
        else
            case $c in
                '"' | "'") q=$c; has=1 ;;
                [[:space:]])
                    if ((has)); then _tk_out+=("$cur"); cur=""; has=0; fi ;;
                *) cur+=$c; has=1 ;;
            esac
        fi
    done
    [[ -z $q ]] || return 1
    if ((has)); then _tk_out+=("$cur"); fi
    return 0
}

# Flags que o usuário NÃO pode injetar via parâmetros: escolhem entrada/saída/
# configuração (poderiam sair do escopo do alvo ou gravar fora do run).
DENY_FLAGS=" o output oa oj od on og config cf dir pc provider-config log l list d domain dl df domain-list "

# sanitize_params FERRAMENTA "string"  -> preenche ARGS_<ferramenta>
sanitize_params() {
    local tool=$1 str=$2 t name
    local -n _sp_ref="ARGS_$tool"
    local -a toks=()
    _sp_ref=()
    tokenize toks "$str" || die "Parâmetros de $tool com aspas não fechadas: $str"
    for t in "${toks[@]}"; do
        if [[ $t =~ [[:cntrl:]] ]] || ((${#t} > 512)); then
            die "Parâmetro inválido em $tool (caractere de controle ou muito longo)"
        fi
        if [[ $t == -* ]]; then
            name=${t#-}; name=${name#-}; name=${name%%=*}; name=${name,,}
            if [[ $DENY_FLAGS == *" $name "* ]]; then
                die "Parâmetro não permitido em $tool: $t (entrada, saída e configuração são controladas pelo ATL4SDNS)"
            fi
        fi
    done
    _sp_ref=("${toks[@]}")
}

# ---------------------------------------------------------------- processos
kill_tree() {
    local sig=${2:-TERM} c
    for c in $(pgrep -P "$1" 2>/dev/null || true); do
        kill_tree "$c" "$sig"
        kill -"$sig" "$c" 2>/dev/null || true
    done
}

# run_bg ROTULO CMD...  -> em paralelo (PARALLEL=true) ou em sequência
run_bg() {
    local label=$1
    shift
    if is_true "$PARALLEL"; then
        "$@" &
        BG_PIDS+=("$!")
        BG_LABELS+=("$label")
        BG_STARTS+=("$(now)")
    else
        "$@"
    fi
}

# wait_bg — espera os jobs em segundo plano; mostra "heartbeat" a cada HEARTBEAT s
wait_bg() {
    local running i msg last t0
    last=$(now)
    while ((${#BG_PIDS[@]})); do
        running=" $(jobs -pr | tr '\n' ' ') "
        msg=""
        for i in "${!BG_PIDS[@]}"; do
            if [[ $running == *" ${BG_PIDS[$i]} "* ]]; then
                msg+="${BG_LABELS[$i]}($(fmt_duration $(($(now) - BG_STARTS[i])))) "
            fi
        done
        [[ -n $msg ]] || break
        sleep 1
        t0=$(now)
        if ((HEARTBEAT > 0 && t0 - last >= HEARTBEAT)); then
            last=$t0
            if ((!QUIET)); then progress "$(ptag) …aguardando: ${msg% }"; else log_info "aguardando: ${msg% }"; fi
        fi
    done
    if ((${#BG_PIDS[@]})); then wait "${BG_PIDS[@]}" 2>/dev/null || true; fi
    BG_PIDS=() BG_LABELS=() BG_STARTS=()
}

# ---------------------------------------------------------------- execução
# exec_tool ROTULO ARQUIVO_SAIDA CMD [ARGS...]
# exec_tool_limited ROTULO ARQUIVO_SAIDA LIMITE_LINHAS CMD [ARGS...]
# Sem shell/eval. stdout -> ARQUIVO_SAIDA; stderr -> $ERR_DIR/ROTULO.err.
# Registra rc, duração e comando em $ERR_DIR/ROTULO.{rc,time,cmd}. Retorna 0 sempre.
# Com limite, a ferramenta recebe SIGPIPE ao atingir N linhas (não gera o resto).
_exec_core() {
    local label=$1 out=$2 lim=$3
    shift 3
    local base=${label%%-*} tvar limit start rc=0 errf="$ERR_DIR/$label.err"
    local -a pre=()
    tvar="TIMEOUT_${base^^}"
    limit=${!tvar:-}
    limit=${limit:-$TOOL_TIMEOUT}
    if ((NICE_LEVEL > 0)); then pre+=(nice -n "$NICE_LEVEL"); fi
    if ((limit > 0)); then pre+=(timeout --kill-after=15 "$limit"); fi

    rm -f "$ERR_DIR/$label.rc" "$ERR_DIR/$label.limited"
    fmt_cmd "$@" >"$ERR_DIR/$label.cmd"
    _log_file CMD "[$label] $(fmt_cmd "$@")${limit:+  (timeout ${limit}s)}"
    vlog "$(tool_title "$base") › $(fmt_cmd "$@")$( ((lim > 0)) && echo " | head -n $lim")"
    start=$(now)

    if ((lim > 0)); then
        rm -f "$ERR_DIR/$label.rcp"
        { "${pre[@]}" "$@" </dev/null 2>"$errf" || printf '%s' "$?" >"$ERR_DIR/$label.rcp"; } | head -n "$lim" >"$out" || true
        [[ -r $ERR_DIR/$label.rcp ]] && rc=$(<"$ERR_DIR/$label.rcp")
        rm -f "$ERR_DIR/$label.rcp"
        if (($(count_lines "$out") >= lim)); then
            : >"$ERR_DIR/$label.limited"
            rc=0
        fi
    else
        "${pre[@]}" "$@" </dev/null >"$out" 2>"$errf" || rc=$?
    fi

    printf '%s' "$(($(now) - start))" >"$ERR_DIR/$label.time"
    printf '%s' "$rc" >"$ERR_DIR/$label.rc"
    return 0
}
exec_tool() { local l=$1 o=$2; shift 2; _exec_core "$l" "$o" 0 "$@"; }
exec_tool_limited() { local l=$1 o=$2 n=$3; shift 3; _exec_core "$l" "$o" "$n" "$@"; }

# ---------------------------------------------------------------- escopo
# normalize_hosts DOMINIO  (stdin -> stdout)
# Extrai somente hostnames de DOMINIO ou *.DOMINIO: minúsculas, sem "*.", sem
# pontos nas pontas, <= 253 chars, únicos. Também limpa a saída "suja" do amass.
# Tokeniza em vez de usar regex com lookbehind (não depende de grep -P).
normalize_hosts() {
    local d=$1 esc
    esc=${d//./\\.}
    LC_ALL=C tr 'A-Z' 'a-z' \
        | LC_ALL=C tr -c 'a-z0-9_.*\n-' '\n' \
        | sed -E 's/^\*\.//; s/^\.+//; s/\.+$//' \
        | grep -E "^([a-z0-9_-]+\.)*${esc}\$" \
        | awk 'length($0) <= 253 && $0 !~ /\.\./' \
        | sort_u || true
}

# build_exclude_regex ARQUIVO  -> imprime regex ERE (um por linha) e valida
# Formatos: host.exato.com | *.sub.com (qualquer subdomínio, não o próprio).
build_exclude_regex() {
    local file=$1 line esc
    [[ -r $file ]] || return 0
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%%#*}
        line=${line//[[:space:]]/}
        line=${line,,}
        [[ -n $line ]] || continue
        if [[ $line =~ ^\*\.([a-z0-9_.-]+)$ ]]; then
            esc=${BASH_REMATCH[1]//./\\.}
            printf '^([a-z0-9_-]+\\.)+%s$\n' "$esc"
        elif [[ $line =~ ^[a-z0-9_.-]+$ ]]; then
            esc=${line//./\\.}
            printf '^%s$\n' "$esc"
        else
            warn "Padrão de exclusão inválido ignorado ($file): $line"
        fi
    done <"$file"
}

# apply_exclusions  (stdin -> stdout) — remove o que casa com $EXCLUDE_RX
apply_exclusions() {
    if [[ -n ${EXCLUDE_RX:-} && -s $EXCLUDE_RX ]]; then
        grep -Ev -f "$EXCLUDE_RX" || true
    else
        cat
    fi
}

# normalize_scope ARQUIVO  — escopo (TARGET) + exclusões, in-place
normalize_scope() {
    local f=$1
    normalize_hosts "$TARGET" <"$f" | apply_exclusions | sort_u >"$f.tmp"
    mv -f "$f.tmp" "$f"
}

# ---------------------------------------------------------------- meta (key=value)
declare -A META=()
meta_load() {
    local f=$1 line
    META=()
    [[ -r $f ]] || return 0
    while IFS= read -r line; do
        [[ $line == [A-Z]*=* ]] && META[${line%%=*}]=${line#*=}
    done <"$f"
}
meta_get() { # arquivo chave
    [[ -r $1 ]] || return 0
    grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2- || true
}
meta_write() {
    local f=$1 k
    for k in $(printf '%s\n' "${!META[@]}" | LC_ALL=C sort); do
        printf '%s=%s\n' "$k" "${META[$k]//$'\n'/ }"
    done | atomic_write "$f"
}
