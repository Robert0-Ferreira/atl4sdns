#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/tools.sh
# Registro de ferramentas: resolução do binário CERTO (identidade, conflitos
# como python-httpx), versões, versões mínimas, sondagem de flags suportadas,
# --check, --install-deps e --update.
# Binários instalados pelo ATL4SDNS ficam em ~/.atl4sdns/bin (prioridade no PATH).
# =====================================================================

[[ -n "${_ATL4SDNS_TOOLS:-}" ]] && return 0
_ATL4SDNS_TOOLS=1

declare -A TOOL_BIN=() TOOL_VER=() TOOL_STATE=() TOOL_NOTE=() DISABLED=()
# nomes alternativos no PATH (Kali empacota o httpx da PD como httpx-toolkit)
declare -A TOOL_NAMES=([httpx]="httpx httpx-toolkit")
# versões mínimas recomendadas (as que oferecem as flags usadas pelo pipeline)
declare -A MIN_VERSION=([subfinder]=2.6.0 [dnsx]=1.2.0 [httpx]=1.6.0 [alterx]=0.0.4 [shuffledns]=1.1.0 [amass]=4.0.0)
declare -A GO_PKG=(
    [subfinder]="github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest"
    [assetfinder]="github.com/tomnomnom/assetfinder@latest"
    [alterx]="github.com/projectdiscovery/alterx/cmd/alterx@latest"
    [dnsx]="github.com/projectdiscovery/dnsx/cmd/dnsx@latest"
    [httpx]="github.com/projectdiscovery/httpx/cmd/httpx@latest"
    [shuffledns]="github.com/projectdiscovery/shuffledns/cmd/shuffledns@latest"
)
INSTALL_ORDER=(subfinder assetfinder amass dnsgen alterx dnsx httpx massdns shuffledns)

# ---------------------------------------------------------------- PATH
setup_path() {
    mkdir -p "$USER_DIR/bin" 2>/dev/null || true
    case ":$PATH:" in *":$USER_DIR/bin:"*) ;; *) PATH="$USER_DIR/bin:$PATH" ;; esac
    export PATH
}

# ---------------------------------------------------------------- help / flags
tool_help_file() {
    local t=$1 f="$TMP_DIR/help.$1" bin=${TOOL_BIN[$1]:-}
    if [[ ! -e $f ]]; then
        : >"$f"
        if [[ -n $bin ]]; then
            if [[ $t == amass ]]; then timeout 10 "$bin" enum -h >"$f" 2>&1 </dev/null || true
            else timeout 10 "$bin" -h >"$f" 2>&1 </dev/null || true
            fi
        fi
    fi
    printf '%s' "$f"
}

# has_flag TOOL FLAG — 0 se o help da ferramenta menciona a flag (ou se o help não pôde ser lido)
has_flag() {
    local f
    f=$(tool_help_file "$1")
    [[ -s $f ]] || return 0
    grep -qE -- "(^|[[:space:],|])$2([[:space:],|=]|\$)" "$f"
}

# add_flag ARRAY TOOL FLAG [VALOR...] — só acrescenta se a ferramenta suporta
add_flag() {
    local -n _af_ref=$1
    local tool=$2 flag=$3
    shift 3
    if has_flag "$tool" "$flag"; then _af_ref+=("$flag" "$@")
    else vlog "$(tool_title "$tool"): flag $flag não suportada nesta versão — omitida"
    fi
}

# ---------------------------------------------------------------- identidade / versão
help_is_pd() { timeout 10 "$1" -h 2>&1 </dev/null | grep -qi 'projectdiscovery'; }

# identity_ok TOOL BIN — httpx precisa ser o da ProjectDiscovery
identity_ok() {
    case $1 in
        httpx) help_is_pd "$2" ;;
        *) return 0 ;;
    esac
}

# resolve_tool NOME — escolhe o 1º binário no PATH (ou alias) com identidade válida
resolve_tool() {
    local t=$1 n cand real seen=" " first="" bad=""
    TOOL_BIN[$t]="" TOOL_STATE[$t]=missing TOOL_NOTE[$t]="" TOOL_VER[$t]=""
    for n in ${TOOL_NAMES[$t]:-$t}; do
        while IFS= read -r cand; do
            [[ -n $cand ]] || continue
            real=$(readlink -f -- "$cand" 2>/dev/null || echo "$cand")
            [[ $seen == *" $real "* ]] && continue
            seen+="$real "
            [[ -n $first ]] || first=$cand
            if identity_ok "$t" "$cand"; then
                TOOL_BIN[$t]=$cand
                TOOL_STATE[$t]=ok
                if [[ -n $bad ]]; then TOOL_NOTE[$t]="ignorado conflito: $bad"; fi
                return 0
            else
                bad+="${bad:+, }$cand"
            fi
        done < <(type -ap "$n" 2>/dev/null || true)
    done
    if [[ -n $bad ]]; then
        TOOL_STATE[$t]=conflict
        TOOL_NOTE[$t]="binário(s) em $bad NÃO é o da ProjectDiscovery (provável pacote Python)"
    fi
    return 0
}

py_pkg_version() { # BIN PACOTE — usa o python da shebang do script
    local bin=$1 pkg=$2 py
    py=$(head -n1 "$(readlink -f -- "$bin")" 2>/dev/null | sed -n 's/^#![[:space:]]*//p' | awk '{print $1}')
    [[ -x $py ]] || py=$(command -v python3 || true)
    [[ -n $py ]] || return 0
    "$py" -c "import importlib.metadata as m,sys;print(m.version('$pkg'))" 2>/dev/null || true
}

probe_version() {
    local t=$1 bin=${TOOL_BIN[$1]:-} out v="" a
    [[ -n $bin ]] || return 0
    case $t in
        assetfinder)
            if command -v go >/dev/null 2>&1; then
                v=$(go version -m "$bin" 2>/dev/null | awk '$1 == "mod" { print $3; exit }' || true)
            fi
            ;;
        dnsgen) v=$(py_pkg_version "$bin" dnsgen) ;;
        massdns) v="" ;;
        *)
            for a in -version --version version; do
                out=$(timeout 10 "$bin" "$a" </dev/null 2>&1 || true)
                v=$(grep -oiE 'version:?[[:space:]]*v?[0-9]+\.[0-9]+(\.[0-9]+)?' <<<"$out" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)
                [[ -n $v ]] || v=$(grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' <<<"$out" | head -n1 || true)
                [[ -n $v ]] && break
            done
            ;;
    esac
    v=${v#v}
    [[ $v == "(devel)" ]] && v=""
    TOOL_VER[$t]=$v
}

resolve_all_tools() {
    local t
    for t in "${TOOLS[@]}" massdns; do resolve_tool "$t"; done
}

# tool_active T — habilitada no perfil E disponível E não desativada
tool_enabled_in_profile() {
    case $1 in
        subfinder | assetfinder | dnsx | httpx) return 0 ;;
        amass | dnsgen | alterx | shuffledns) local v="${1^^}_ENABLED"; is_true "${!v}" ;;
        *) return 1 ;;
    esac
}
tool_active() { tool_enabled_in_profile "$1" && [[ ${TOOL_STATE[$1]:-} == ok && -z ${DISABLED[$1]:-} ]]; }

# ---------------------------------------------------------------- hints
tool_hint() {
    case $1 in
        subfinder | alterx | dnsx | httpx | shuffledns | assetfinder) echo "atl4sdns --install-deps --only $1" ;;
        amass) echo "atl4sdns --install-deps --only amass   (ou: sudo apt install amass)" ;;
        dnsgen) echo "atl4sdns --install-deps --only dnsgen   (pipx/venv)" ;;
        massdns) echo "atl4sdns --install-deps --only massdns   (precisa de git, make, gcc)" ;;
        jq) echo "sudo apt install jq" ;;
        curl) echo "sudo apt install curl" ;;
    esac
}

# ---------------------------------------------------------------- política de execução
# check_runtime_tools — hard: dnsx, httpx, jq. Demais ausentes: degradam (ou --strict aborta).
check_runtime_tools() {
    local t missing=0 degraded=0 active=0
    resolve_all_tools
    for t in jq; do
        command -v "$t" >/dev/null 2>&1 || { err "Ferramenta não encontrada: $t"; printf '       Instale com: %s\n' "$(tool_hint "$t")" >&2; missing=$((missing + 1)); }
    done
    for t in dnsx httpx; do
        case ${TOOL_STATE[$t]} in
            ok) ;;
            conflict)
                err "Conflito de ferramenta: $t — ${TOOL_NOTE[$t]}"
                printf '       Instale a versão correta: %s\n' "$(tool_hint "$t")" >&2
                missing=$((missing + 1)) ;;
            *)
                err "Ferramenta não encontrada: $t"
                printf '       Instale com: %s\n' "$(tool_hint "$t")" >&2
                missing=$((missing + 1)) ;;
        esac
    done
    if ((missing > 0)); then die "$missing dependência(s) obrigatória(s) ausente(s). Veja: atl4sdns --check"; fi

    for t in subfinder assetfinder amass dnsgen alterx shuffledns; do
        tool_enabled_in_profile "$t" || continue
        if [[ ${TOOL_STATE[$t]} != ok ]]; then
            if ((STRICT)); then
                err "Ferramenta ${TOOL_STATE[$t]/missing/não encontrada}: $t"
                printf '       %s\n' "$(tool_hint "$t")" >&2
                missing=$((missing + 1))
            else
                warn "$(tool_title "$t") indisponível (${TOOL_STATE[$t]}) — estágio será IGNORADO. $(tool_hint "$t")"
                DISABLED[$t]=1
                degraded=$((degraded + 1))
            fi
        fi
    done
    if ((missing > 0)); then die "Modo --strict: dependências ausentes."; fi

    for t in subfinder assetfinder amass shuffledns; do tool_active "$t" && active=$((active + 1)); done
    if ((active == 0)); then die "Nenhuma fonte de descoberta disponível (subfinder/assetfinder/amass/shuffledns)."; fi
    DEGRADED_TOOLS=$degraded

    if tool_active shuffledns; then
        SHUF_OK=1
        if [[ ${TOOL_STATE[massdns]} != ok ]]; then warn "MassDNS ausente — ShuffleDNS ignorado. $(tool_hint massdns)"; SHUF_OK=0; fi
        if [[ ! -r $WORDLIST_DNS ]]; then warn "Wordlist DNS ausente ($WORDLIST_DNS) — ShuffleDNS ignorado. Instale: sudo apt install seclists"; SHUF_OK=0; fi
        if [[ ! -s $RESOLVERS_FILE ]]; then warn "Resolvers ausentes ($RESOLVERS_FILE) — ShuffleDNS ignorado. Execute: atl4sdns --update-resolvers"; SHUF_OK=0; fi
        ((SHUF_OK)) || DISABLED[shuffledns]=1
    fi
}

# probe_all_caps — gera os caches de help em paralelo
probe_all_caps() {
    local t
    for t in "${TOOLS[@]}"; do
        tool_active "$t" || continue
        tool_help_file "$t" >/dev/null &
    done
    wait
}

# ---------------------------------------------------------------- --version
cmd_version() {
    local t
    printf 'ATL4SDNS v%s\n\n' "$ATL4SDNS_VERSION"
    resolve_all_tools
    for t in "${TOOLS[@]}" massdns; do
        probe_version "$t"
        case ${TOOL_STATE[$t]} in
            ok) printf '%-12s %s\n' "$(tool_title "$t"):" "${TOOL_VER[$t]:-n/d}" ;;
            conflict) printf '%-12s conflito (%s)\n' "$(tool_title "$t"):" "${TOOL_NOTE[$t]}" ;;
            *) printf '%-12s não instalado\n' "$(tool_title "$t"):" ;;
        esac
    done
}

# ---------------------------------------------------------------- --check
cmd_check() {
    local t st ver min note bad=0 warn_n=0 col pc
    local -a env_missing=()
    mk_tmp
    resolve_all_tools
    printf '\n%sATL4SDNS v%s — verificação de dependências%s  (perfil: %s)\n\n' "$C_BOLD" "$ATL4SDNS_VERSION" "$C_RESET" "$PERFIL"
    printf '  %-12s %-10s %-9s %-11s %s\n' FERRAMENTA ESTADO VERSÃO RECOMENDADA CAMINHO
    printf '  %s\n' "-----------------------------------------------------------------------"
    for t in "${TOOLS[@]}" massdns; do
        probe_version "$t"
        ver=${TOOL_VER[$t]:-}
        min=${MIN_VERSION[$t]:-}
        note=""
        case ${TOOL_STATE[$t]} in
            ok)
                st=OK col=$C_GREEN
                if [[ -n $min && -n $ver ]] && ! ver_ge "$ver" "$min"; then st=ANTIGA col=$C_YELLOW; note="versão $ver < recomendada $min — atl4sdns --update"; warn_n=$((warn_n + 1)); fi
                if [[ -n ${TOOL_NOTE[$t]} ]]; then note="${TOOL_NOTE[$t]}"; fi
                ;;
            conflict) st=CONFLITO col=$C_RED; note="${TOOL_NOTE[$t]}"; bad=$((bad + 1)) ;;
            *)
                st=AUSENTE col=$C_RED
                if tool_enabled_in_profile "$t" || [[ $t == massdns && ( $PERFIL == aggressive || $PERFIL == deep ) ]]; then
                    note="instale: $(tool_hint "$t")"
                    case $t in dnsx | httpx) bad=$((bad + 1)) ;; *) warn_n=$((warn_n + 1)) ;; esac
                else
                    st=OPCIONAL col=$C_DIM; note="desativada no perfil $PERFIL"
                fi
                ;;
        esac
        printf '  %-12s %s%-10s%s %-9s %-11s %s\n' "$(tool_title "$t")" "$col" "$st" "$C_RESET" "${ver:--}" "${min:+>=$min}" "${TOOL_BIN[$t]:--}"
        if [[ -n $note ]]; then printf '  %s%12s ↳ %s%s\n' "$C_DIM" "" "$note" "$C_RESET"; fi
    done

    printf '\n  %sAmbiente%s\n' "$C_BOLD" "$C_RESET"
    for t in jq curl; do
        if command -v "$t" >/dev/null 2>&1; then printf '  %s[ OK ]%s %-14s %s\n' "$C_GREEN" "$C_RESET" "$t" "$(command -v "$t")"
        else printf '  %s[FALTA]%s %-14s %s\n' "$C_RED" "$C_RESET" "$t" "$(tool_hint "$t")"; bad=$((bad + 1)); fi
    done
    for t in go git make gcc python3 flock; do
        if command -v "$t" >/dev/null 2>&1; then printf '  %s[ OK ]%s %-14s %s\n' "$C_GREEN" "$C_RESET" "$t" "$(command -v "$t")"
        else printf '  %s[ -- ]%s %-14s (necessário só para --install-deps)\n' "$C_YELLOW" "$C_RESET" "$t"; fi
    done
    if [[ -d $SECLISTS_DIR/Discovery/DNS ]]; then printf '  %s[ OK ]%s %-14s %s\n' "$C_GREEN" "$C_RESET" seclists "$SECLISTS_DIR"
    else printf '  %s[ -- ]%s %-14s ausente (perfis aggressive/deep): sudo apt install seclists\n' "$C_YELLOW" "$C_RESET" seclists; fi
    if [[ -s $RESOLVERS_FILE ]]; then printf '  %s[ OK ]%s %-14s %s (%s)\n' "$C_GREEN" "$C_RESET" resolvers "$RESOLVERS_FILE" "$(count_lines "$RESOLVERS_FILE")"
    else printf '  %s[ -- ]%s %-14s ausente: atl4sdns --update-resolvers\n' "$C_YELLOW" "$C_RESET" resolvers; fi
    pc="${XDG_CONFIG_HOME:-${HOME:-/root}/.config}/subfinder/provider-config.yaml"
    if [[ -f $PROJECT_ROOT/config/subfinder-provider.yaml ]] || { [[ -f $pc ]] && grep -qvE '^[[:space:]]*(#|$)' "$pc"; }; then
        printf '  %s[ OK ]%s %-14s chaves de API configuradas\n' "$C_GREEN" "$C_RESET" "subfinder-keys"
    else
        printf '  %s[ -- ]%s %-14s sem chaves de API: a cobertura do subfinder fica reduzida (%s)\n' "$C_YELLOW" "$C_RESET" "subfinder-keys" "$pc"
    fi
    printf '  %s[INFO]%s %-14s %s (prioridade no PATH)\n' "$C_BLUE" "$C_RESET" "bin do ATL4SDNS" "$USER_DIR/bin"

    printf '\n'
    if ((bad > 0)); then printf '  %sResultado: %d problema(s) bloqueante(s), %d aviso(s).%s\n\n' "$C_RED" "$bad" "$warn_n" "$C_RESET"; return 1; fi
    if ((warn_n > 0)); then printf '  %sResultado: pronto, com %d aviso(s). Corrija com: atl4sdns --install-deps%s\n\n' "$C_YELLOW" "$warn_n" "$C_RESET"; return 0; fi
    printf '  %sResultado: tudo certo.%s\n\n' "$C_GREEN" "$C_RESET"
}

# ---------------------------------------------------------------- --install-deps
run_cmd() { # imprime e executa (ou só imprime em --dry-run)
    printf '  %s+ %s%s\n' "$C_DIM" "$(fmt_cmd "$@")" "$C_RESET"
    log_info "install: $(fmt_cmd "$@")"
    if ((DRY_RUN)); then return 0; fi
    "$@"
}

confirm() {
    local ans
    if ((ASSUME_YES)); then return 0; fi
    if [[ ! -t 0 ]]; then err "Confirmação necessária e não há terminal. Use --yes."; return 1; fi
    read -r -p "$1 [s/N] " ans
    [[ ${ans,,} == s* || ${ans,,} == y* ]]
}

install_one() { # tool
    local t=$1 tmp rc=0
    printf '\n%s▸ %s%s\n' "$C_BOLD" "$(tool_title "$t")" "$C_RESET"
    case $t in
        subfinder | assetfinder | alterx | dnsx | httpx | shuffledns)
            run_cmd env GOBIN="$USER_DIR/bin" go install -v "${GO_PKG[$t]}" || rc=$? ;;
        amass)
            run_cmd env GOBIN="$USER_DIR/bin" go install -v github.com/owasp-amass/amass/v4/...@latest \
                || run_cmd env GOBIN="$USER_DIR/bin" go install -v github.com/owasp-amass/amass/v4/...@master || rc=$? ;;
        dnsgen)
            if command -v pipx >/dev/null 2>&1; then
                run_cmd env PIPX_HOME="$USER_DIR/pipx" PIPX_BIN_DIR="$USER_DIR/bin" pipx install --force dnsgen || rc=$?
            else
                run_cmd python3 -m venv "$USER_DIR/venv" \
                    && run_cmd "$USER_DIR/venv/bin/pip" install --upgrade dnsgen \
                    && run_cmd ln -sf "$USER_DIR/venv/bin/dnsgen" "$USER_DIR/bin/dnsgen" || rc=$?
            fi ;;
        massdns)
            tmp=$(mktemp -d)
            run_cmd git clone --depth 1 https://github.com/blechschmidt/massdns "$tmp/massdns" \
                && run_cmd make -C "$tmp/massdns" \
                && run_cmd install -m 755 "$tmp/massdns/bin/massdns" "$USER_DIR/bin/massdns" || rc=$?
            rm -rf "$tmp" ;;
    esac
    return "$rc"
}

env_requirements() { # tool -> lista do que falta no ambiente
    local t=$1 miss=()
    case $t in
        subfinder | assetfinder | alterx | dnsx | httpx | shuffledns | amass)
            command -v go >/dev/null 2>&1 || miss+=("go (>=1.21): sudo apt install golang-go  — ou https://go.dev/dl/") ;;
        dnsgen)
            command -v python3 >/dev/null 2>&1 || miss+=("python3: sudo apt install python3 python3-venv pipx") ;;
        massdns)
            for x in git make gcc; do command -v "$x" >/dev/null 2>&1 || miss+=("$x: sudo apt install git make gcc"); done ;;
    esac
    ((${#miss[@]})) && printf '%s\n' "${miss[@]}"
    return 0
}

cmd_install_deps() {
    local -a want=() todo=() blockers=()
    local t b gv failed=0 ok_after
    mk_tmp
    log_init
    resolve_all_tools

    if ((${#ONLY[@]})); then
        for t in "${ONLY[@]}"; do
            [[ " ${INSTALL_ORDER[*]} " == *" $t "* ]] || die "Ferramenta desconhecida em --only: $t (use: ${INSTALL_ORDER[*]})"
            want+=("$t")
        done
    else
        want=("${INSTALL_ORDER[@]}")
    fi

    for t in "${INSTALL_ORDER[@]}"; do
        [[ " ${want[*]} " == *" $t "* ]] || continue
        probe_version "$t"
        if ((FORCE)); then todo+=("$t"); continue; fi
        case ${TOOL_STATE[$t]} in
            ok)
                if [[ -n ${MIN_VERSION[$t]:-} && -n ${TOOL_VER[$t]} ]] && ! ver_ge "${TOOL_VER[$t]}" "${MIN_VERSION[$t]}"; then todo+=("$t"); fi ;;
            *) todo+=("$t") ;;
        esac
    done

    printf '\n%sATL4SDNS — instalação de dependências%s\n' "$C_BOLD" "$C_RESET"
    printf 'Destino (sem root): %s\n' "$USER_DIR/bin"
    if ((${#todo[@]} == 0)); then printf '\n%sNada a instalar: tudo presente e compatível.%s (use --force para reinstalar)\n\n' "$C_GREEN" "$C_RESET"; return 0; fi
    printf 'A instalar : %s\n' "${todo[*]}"

    if command -v go >/dev/null 2>&1; then
        gv=$(go version 2>/dev/null | grep -oE 'go[0-9]+\.[0-9]+' | head -n1 | sed 's/^go//')
        if [[ -n $gv ]] && ! ver_ge "$gv" 1.21; then warn "Go $gv é antigo; as ferramentas ProjectDiscovery pedem Go >= 1.21."; fi
    fi
    for t in "${todo[@]}"; do
        while IFS= read -r b; do [[ -n $b ]] && blockers+=("$b"); done < <(env_requirements "$t")
    done
    if ((${#blockers[@]})); then
        printf '\n%sPré-requisitos ausentes no sistema (o ATL4SDNS não instala pacotes do sistema):%s\n' "$C_YELLOW" "$C_RESET"
        printf '%s\n' "${blockers[@]}" | sort -u | sed 's/^/  - /'
        if ((!DRY_RUN)); then die "Instale os pré-requisitos e rode novamente (ou use --dry-run para ver os comandos)."; fi
    fi

    ((DRY_RUN)) && printf '\n%s[dry-run] nenhum comando será executado.%s\n' "$C_YELLOW" "$C_RESET"
    if ! ((DRY_RUN)) && ! confirm "Executar a instalação acima?"; then echo "Cancelado."; return 1; fi

    for t in "${todo[@]}"; do
        if ! install_one "$t"; then err "Falha ao instalar $t"; failed=$((failed + 1)); fi
    done
    if ((DRY_RUN)); then printf '\n'; return 0; fi

    printf '\n%sValidação pós-instalação%s\n' "$C_BOLD" "$C_RESET"
    resolve_all_tools
    for t in "${todo[@]}"; do
        probe_version "$t"
        ok_after=1
        [[ ${TOOL_STATE[$t]} == ok ]] || ok_after=0
        if ((ok_after)) && [[ -n ${MIN_VERSION[$t]:-} && -n ${TOOL_VER[$t]} ]] && ! ver_ge "${TOOL_VER[$t]}" "${MIN_VERSION[$t]}"; then ok_after=0; fi
        if ((ok_after)); then printf '  %s[ OK ]%s %-12s %s\n' "$C_GREEN" "$C_RESET" "$(tool_title "$t")" "${TOOL_VER[$t]:-instalado}"
        else printf '  %s[FALHA]%s %-12s estado=%s versão=%s (mín. %s)\n' "$C_RED" "$C_RESET" "$(tool_title "$t")" "${TOOL_STATE[$t]}" "${TOOL_VER[$t]:--}" "${MIN_VERSION[$t]:--}"; failed=$((failed + 1)); fi
    done
    printf '\n'
    if ((failed > 0)); then return 1; fi
    echo "Concluído. Rode: atl4sdns --check"
}

# ---------------------------------------------------------------- --update
cmd_update() {
    local t src tmp newv
    mk_tmp
    log_init
    resolve_all_tools

    if ((!SELF_ONLY)); then
        printf '\n%sAtualizando dependências%s (em %s)\n' "$C_BOLD" "$C_RESET" "$USER_DIR/bin"
        local -a upd=()
        for t in "${INSTALL_ORDER[@]}"; do
            if [[ ${TOOL_STATE[$t]} == ok ]] || ((FORCE)); then upd+=("$t"); fi
        done
        if ((${#upd[@]} == 0)); then echo "Nenhuma dependência instalada para atualizar. Use: atl4sdns --install-deps"
        else
            for t in "${upd[@]}"; do probe_version "$t"; printf '  %-12s atual: %s\n' "$(tool_title "$t")" "${TOOL_VER[$t]:-n/d}"; done
            ONLY=("${upd[@]}") FORCE=1
            cmd_install_deps || warn "Algumas dependências não foram atualizadas."
        fi
    fi

    if ((!DEPS_ONLY)); then
        printf '\n%sAtualizando o ATL4SDNS%s (instalado v%s em %s)\n' "$C_BOLD" "$C_RESET" "$ATL4SDNS_VERSION" "$ATL4S_HOME"
        src=$UPDATE_SOURCE
        if [[ -d $ATL4S_HOME/.git ]]; then
            printf '  Instalação é um clone git.\n'
            run_cmd git -C "$ATL4S_HOME" pull --ff-only || warn "git pull falhou (permissões em /opt? tente: sudo atl4sdns --update --self-only)"
        elif [[ -z $src ]]; then
            printf '  Nenhuma fonte de atualização configurada.\n'
            printf '  Defina UPDATE_SOURCE=https://.../atl4sdns.git em ~/.atl4sdns/atl4sdns.conf\n'
            printf '  ou reinstale manualmente: sudo ./install.sh (a versão anterior fica em /opt/atl4sdns.bak).\n'
        elif [[ ! $src =~ ^https://[^[:space:]]+$ ]]; then
            err "UPDATE_SOURCE precisa ser uma URL https:// (valor: $src)"
        else
            command -v git >/dev/null 2>&1 || die "git é necessário para atualizar a partir de UPDATE_SOURCE"
            tmp=$(mktemp -d)
            run_cmd git clone --depth 1 "$src" "$tmp/src" || { rm -rf "$tmp"; return 1; }
            newv=$(sed -n 's/^readonly ATL4SDNS_VERSION="\(.*\)"/\1/p' "$tmp/src/lib/config.sh" 2>/dev/null | head -n1)
            printf '  Fonte: %s\n  Versão instalada: %s  |  disponível: %s  |  commit: %s\n' "$src" "$ATL4SDNS_VERSION" "${newv:-?}" "$(git -C "$tmp/src" rev-parse --short HEAD 2>/dev/null)"
            if [[ -n $newv ]] && ((!FORCE)) && ! ver_ge "$newv" "$ATL4SDNS_VERSION"; then echo "  Já está atualizado."
            elif [[ -n $newv && $newv == "$ATL4SDNS_VERSION" ]] && ((!FORCE)); then echo "  Já está atualizado."
            else
                printf '  %sAtenção:%s isto executa o install.sh do repositório acima com sudo. Revise o código antes.\n' "$C_YELLOW" "$C_RESET"
                if confirm "Instalar a nova versão?"; then
                    (cd "$tmp/src" && sudo ./install.sh) || warn "Instalação falhou."
                fi
            fi
            rm -rf "$tmp"
        fi
    fi
    printf '\n'
}

# ---------------------------------------------------------------- --update-resolvers
update_resolvers() {
    local tmp
    command -v curl >/dev/null 2>&1 || die "curl é necessário para --update-resolvers"
    [[ $RESOLVERS_URL =~ ^https://[^[:space:]]+$ ]] || die "RESOLVERS_URL inválida: $RESOLVERS_URL"
    mkdir -p "$(dirname "$RESOLVERS_FILE")"
    tmp=$(mktemp)
    info "Baixando resolvers: $RESOLVERS_URL"
    if ! curl -fsSL --retry 3 --connect-timeout 10 -o "$tmp" "$RESOLVERS_URL"; then rm -f "$tmp"; die "Falha ao baixar resolvers."; fi
    grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' "$tmp" | LC_ALL=C sort -u >"$tmp.ok" || true
    if (($(count_lines "$tmp.ok") < 5)); then rm -f "$tmp" "$tmp.ok"; die "Lista de resolvers inválida (poucos IPs válidos)."; fi
    mv -f "$tmp.ok" "$RESOLVERS_FILE"
    rm -f "$tmp"
    info "Resolvers atualizados: $(count_lines "$RESOLVERS_FILE") em $RESOLVERS_FILE"
}
