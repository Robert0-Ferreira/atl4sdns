#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/config.sh
# Versão, chaves de configuração (com tipo), parser SEGURO de .conf
# (nunca executa nada) e carga em camadas.
#
# Precedência (menor -> maior):
#   config/atl4sdns.conf  (instalação)
#   config/<perfil>.conf  (instalação)
#   ~/.atl4sdns/atl4sdns.conf
#   ~/.atl4sdns/profiles/<perfil>.conf
#   <projeto>/atl4s.project
#   <projeto>/config/atl4sdns.conf
#   <projeto>/config/<perfil>.conf
#   linha de comando
# =====================================================================

[[ -n "${_ATL4SDNS_CONFIG:-}" ]] && return 0
_ATL4SDNS_CONFIG=1

readonly ATL4SDNS_VERSION="1.6"
readonly ATL4S_PROJECT_SCHEMA=1

PROFILES=(light normal aggressive deep)
TOOLS=(subfinder assetfinder amass dnsgen alterx shuffledns dnsx httpx)
SUBCOMMANDS=(init history export verify)

# ---- chaves aceitas (whitelist) e seus tipos --------------------------
declare -A CONF_TYPE=()
_reg() { local t=$1 k; shift; for k in "$@"; do CONF_TYPE[$k]=$t; done; }
_reg path WORKSPACE LEGACY_ALVOS_DIR SECLISTS_DIR LOG_DIR RESOLVERS_FILE WORDLIST_DNS CORP_ENV_WORDLIST TEMPLATES_DIR
_reg str  PROBE_NOWEB_PORTS RESOLVERS_URL UPDATE_SOURCE DEFAULT_PROFILE SORT_BUFFER BULK_RESOLVE \
          PROJECT_NAME PROJECT_CREATED PROJECT_CREATED_BY
_reg int  PROJECT_SCHEMA THREADS_HTTPX THREADS_DNSX RATE_DNS RATE_HTTP TOOL_TIMEOUT \
          PERMUTATION_LIMIT PERMUTATION_SEEDS_MAX JOBS BULK_RESOLVE_MIN NICE_LEVEL HEARTBEAT
_reg bool DNSX_WILDCARD_FILTER CARRY_FORWARD PARALLEL ANIMATION PD_DISABLE_UPDATE_CHECK PROBE_BOTH_SCHEMES PROBE_TLS_NAMES
for _t in "${TOOLS[@]}"; do
    _reg params "${_t^^}_PARAMS"
    _reg int "TIMEOUT_${_t^^}"
done
for _t in amass dnsgen alterx shuffledns; do _reg bool "${_t^^}_ENABLED"; done
unset _t

# Chaves que só valem em configuração global/usuário (um projeto de terceiros
# não pode redirecionar logs, fonte de update, caminhos do sistema...).
GLOBAL_ONLY_KEYS=" WORKSPACE LEGACY_ALVOS_DIR SECLISTS_DIR LOG_DIR RESOLVERS_URL UPDATE_SOURCE TEMPLATES_DIR "
# Chaves que só fazem sentido no arquivo atl4s.project.
MARKER_ONLY_KEYS=" PROJECT_NAME PROJECT_SCHEMA PROJECT_CREATED PROJECT_CREATED_BY "

declare -A CLI_OVR=()      # overrides da linha de comando (aplicados por último)
CONF_LOADED=()             # arquivos efetivamente lidos (para --show-config)

set_defaults() {
    USER_DIR="${ATL4SDNS_USER_DIR:-${HOME:-/root}/.atl4sdns}"

    WORKSPACE=""
    LEGACY_ALVOS_DIR=""
    SECLISTS_DIR=""
    LOG_DIR="$USER_DIR/logs"
    TEMPLATES_DIR=""
    RESOLVERS_FILE="$USER_DIR/resolvers.txt"
    RESOLVERS_URL="https://raw.githubusercontent.com/trickest/resolvers/main/resolvers-trusted.txt"
    UPDATE_SOURCE=""
    WORDLIST_DNS=""
    CORP_ENV_WORDLIST=""
    DEFAULT_PROFILE=""

    PROJECT_NAME="" PROJECT_SCHEMA=0 PROJECT_CREATED="" PROJECT_CREATED_BY=""

    THREADS_HTTPX=100
    THREADS_DNSX=100
    RATE_DNS=0
    RATE_HTTP=0
    TOOL_TIMEOUT=0
    PERMUTATION_LIMIT=500000
    PERMUTATION_SEEDS_MAX=20000
    JOBS=1
    BULK_RESOLVE=auto
    BULK_RESOLVE_MIN=20000
    NICE_LEVEL=0
    HEARTBEAT=60
    SORT_BUFFER=256M

    DNSX_WILDCARD_FILTER=true
    CARRY_FORWARD=true
    PARALLEL=true
    ANIMATION=false
    PROBE_BOTH_SCHEMES=true      # sonda HTTP e HTTPS de cada host (httpx -nf), não só o primeiro que responder
    PD_DISABLE_UPDATE_CHECK=true
    PROBE_TLS_NAMES=true         # lê os nomes (SAN) dos certificados TLS e lista os que ainda não são subdomínios conhecidos
    PROBE_NOWEB_PORTS="8080,8443,8000,8008,8888,9000,9443"   # 2ª chance (só p/ hosts que resolvem e não respondem em 80/443); vazio desliga

    SUBFINDER_PARAMS="-silent"
    ASSETFINDER_PARAMS=""
    AMASS_PARAMS="-passive"
    DNSGEN_PARAMS=""
    ALTERX_PARAMS=""
    SHUFFLEDNS_PARAMS=""
    DNSX_PARAMS="-silent"
    HTTPX_PARAMS="-silent"

    AMASS_ENABLED=false
    DNSGEN_ENABLED=false
    ALTERX_ENABLED=false
    SHUFFLEDNS_ENABLED=false

    TIMEOUT_SUBFINDER="" TIMEOUT_ASSETFINDER="" TIMEOUT_AMASS="" TIMEOUT_DNSGEN=""
    TIMEOUT_ALTERX="" TIMEOUT_SHUFFLEDNS="" TIMEOUT_DNSX="" TIMEOUT_HTTPX=""
}

# parse_conf_file ARQUIVO ESCOPO(global|project|marker)
# Lê CHAVE=valor. Nada é executado: o valor é atribuído literalmente, só para
# chaves da whitelist, com tipo validado. Arquivos graváveis por group/other
# ou de outro dono são ignorados.
parse_conf_file() {
    local file=$1 scope=${2:-global} line key val lineno=0 mode owner ctype
    local re_kv='^([A-Z][A-Z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$'
    local re_dq='^"(.*)"$' re_sq="^'(.*)'\$"

    [[ -f $file && -r $file ]] || return 0

    mode=$(stat -c '%a' "$file" 2>/dev/null || echo 600)
    owner=$(stat -c '%u' "$file" 2>/dev/null || echo 0)
    if (((8#$mode & 8#022) != 0)); then
        warn "Configuração ignorada (gravável por outros, modo $mode): $file"
        return 0
    fi
    if [[ $owner != 0 && $owner != "$EUID" ]]; then
        warn "Configuração ignorada (pertence a outro usuário): $file"
        return 0
    fi
    CONF_LOADED+=("$file")

    while IFS= read -r line || [[ -n $line ]]; do
        lineno=$((lineno + 1))
        line=${line%$'\r'}
        line=${line#"${line%%[![:space:]]*}"}
        if [[ -z $line || $line == \#* ]]; then continue; fi

        # marcador criado por versões antigas do ATL4SAPP (schema= name= created= tool=): equivalente, sem aviso
        if [[ $scope == marker && $line =~ ^(schema|name|created|tool)= ]]; then continue; fi
        if [[ ! $line =~ $re_kv ]]; then
            warn "$file:$lineno: linha ignorada (use CHAVE=valor)"
            continue
        fi
        key=${BASH_REMATCH[1]}
        val=${BASH_REMATCH[2]}
        val=${val%"${val##*[![:space:]]}"}
        if [[ $val =~ $re_dq ]]; then val=${BASH_REMATCH[1]}
        elif [[ $val =~ $re_sq ]]; then val=${BASH_REMATCH[1]}
        fi

        ctype=${CONF_TYPE[$key]:-}
        if [[ -z $ctype ]]; then
            warn "$file:$lineno: chave desconhecida ignorada: $key"
            continue
        fi
        if [[ $scope == project && $GLOBAL_ONLY_KEYS == *" $key "* ]]; then
            warn "$file:$lineno: $key só é aceita na configuração global/usuário — ignorada"
            continue
        fi
        if [[ $scope != marker && $MARKER_ONLY_KEYS == *" $key "* ]]; then continue; fi
        case $ctype in
            int)
                if [[ -n $val && ! $val =~ ^[0-9]+$ ]]; then
                    warn "$file:$lineno: $key deve ser inteiro (valor: '$val')"; continue
                fi ;;
            bool)
                val=${val,,}
                if [[ $val != true && $val != false ]]; then
                    warn "$file:$lineno: $key deve ser true|false (valor: '$val')"; continue
                fi ;;
        esac
        if [[ $val == *$'\n'* ]]; then continue; fi
        printf -v "$key" '%s' "$val"
    done <"$file"
}

# Expande tokens ${HOME} ${USER_DIR} ${ATL4S_HOME} ${SECLISTS_DIR} ${PROJECT_ROOT} e ~/
expand_all() {
    local pass k v tok ctype
    for pass in 1 2 3; do
        for k in "${!CONF_TYPE[@]}"; do
            ctype=${CONF_TYPE[$k]}
            [[ $ctype == path || $ctype == str || $ctype == params ]] || continue
            v=${!k:-}
            if [[ $v != *'${'* && $v != '~/'* ]]; then continue; fi
            for tok in HOME ATL4S_HOME USER_DIR SECLISTS_DIR PROJECT_ROOT; do
                v=${v//"\${$tok}"/${!tok:-}}
            done
            if [[ $v == '~/'* ]]; then v="${HOME:-/root}/${v:2}"; fi
            printf -v "$k" '%s' "$v"
        done
    done
}

apply_cli_overrides() {
    local k
    for k in "${!CLI_OVR[@]}"; do printf -v "$k" '%s' "${CLI_OVR[$k]}"; done
}

detect_seclists() {
    local d
    if [[ -n $SECLISTS_DIR && -d $SECLISTS_DIR ]]; then return 0; fi
    for d in /usr/share/seclists /usr/share/wordlists/seclists /opt/seclists \
        "${HOME:-/root}/.local/share/seclists" "${HOME:-/root}/SecLists"; do
        if [[ -d $d/Discovery/DNS ]]; then SECLISTS_DIR=$d; return 0; fi
    done
    SECLISTS_DIR=${SECLISTS_DIR:-/usr/share/seclists}
}

# load_config — chamada duas vezes: antes (sem projeto) e depois de resolvê-lo.
load_config() {
    set_defaults
    CONF_LOADED=()
    local pf="${PERFIL:-normal}"
    [[ -r $ATL4S_HOME/config/atl4sdns.conf ]] || die "Configuração global não encontrada: $ATL4S_HOME/config/atl4sdns.conf"
    [[ -r $ATL4S_HOME/config/$pf.conf ]] || die "Arquivo de perfil não encontrado: $ATL4S_HOME/config/$pf.conf"

    parse_conf_file "$ATL4S_HOME/config/atl4sdns.conf" global
    parse_conf_file "$ATL4S_HOME/config/$pf.conf" global
    parse_conf_file "$USER_DIR/atl4sdns.conf" global
    parse_conf_file "$USER_DIR/profiles/$pf.conf" global
    if [[ -n ${PROJECT_ROOT:-} ]]; then
        parse_conf_file "$PROJECT_ROOT/atl4s.project" marker
        parse_conf_file "$PROJECT_ROOT/config/atl4sdns.conf" project
        parse_conf_file "$PROJECT_ROOT/config/$pf.conf" project
    fi
    apply_cli_overrides
    detect_seclists
    expand_all
    # SECLISTS_DIR pode ter sido usado antes de expandir; refaz tokens dependentes
    expand_all
}

is_profile() { local p; for p in "${PROFILES[@]}"; do [[ $1 == "$p" ]] && return 0; done; return 1; }
is_subcommand() { local p; for p in "${SUBCOMMANDS[@]}"; do [[ $1 == "$p" ]] && return 0; done; return 1; }

validate_config() {
    local t k
    if ((JOBS < 1 || JOBS > 8)); then die "JOBS deve estar entre 1 e 8 (valor: $JOBS)"; fi
    if ((NICE_LEVEL > 19)); then die "NICE_LEVEL deve estar entre 0 e 19 (valor: $NICE_LEVEL)"; fi
    [[ $BULK_RESOLVE =~ ^(auto|true|false)$ ]] || die "BULK_RESOLVE deve ser auto|true|false (valor: $BULK_RESOLVE)"
    [[ $SORT_BUFFER =~ ^[0-9]+[KMGkmg%]?$ ]] || die "SORT_BUFFER inválido: $SORT_BUFFER"
    if [[ -n $DEFAULT_PROFILE ]] && ! is_profile "$DEFAULT_PROFILE"; then
        die "DEFAULT_PROFILE inválido: $DEFAULT_PROFILE (use: ${PROFILES[*]})"
    fi
    for t in "${TOOLS[@]}"; do
        k="${t^^}_PARAMS"
        sanitize_params "$t" "${!k}"
    done
}
