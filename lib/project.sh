#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — lib/project.sh
# Conceito de PROJETO: resolução (--project / --workspace / env / config /
# diretório atual / atl4s.project), init, modo legado, alvos, runs, latest,
# baseline e proteção contra path traversal.
#
# Layout de um projeto:
#   atl4s.project            marcador (CHAVE=valor)
#   config/                  atl4sdns.conf, <perfil>.conf, resolvers.txt, ...
#   inputs/                  targets.txt, exclude.txt, seeds.txt
#   dns/<dominio>/runs/<id>/ resultados versionados (nunca sobrescritos)
#   dns/<dominio>/latest     -> runs/<id>
#   apps/                    reservado ao ATL4SAPP
#   reports/<id>/            exportações (json/csv/html)
#   history/                 assets-history.json, first-seen.tsv, audit.log
#   all-subs.txt all-valid.txt all-alive.txt   inventário consolidado
# =====================================================================

[[ -n "${_ATL4SDNS_PROJECT:-}" ]] && return 0
_ATL4SDNS_PROJECT=1

PROJECT_ROOT="" PROJECT_REAL="" PROJECT_MODE="" PROJECT_LABEL="" WORKSPACE_SRC=""
CLI_PROJECT="" CLI_WORKSPACE="" CLI_LEGACY=0
RUN_DIR="" RUN_ID="" BASELINE_DIR="" BASELINE_KIND=""

# ---------------------------------------------------------------- localização
expand_tilde() {
    case $1 in
        '~') printf '%s' "${HOME:-/root}" ;;
        '~/'*) printf '%s/%s' "${HOME:-/root}" "${1:2}" ;;
        *) printf '%s' "$1" ;;
    esac
}

# find_marker_up DIR — sobe até 8 níveis procurando atl4s.project
find_marker_up() {
    local d i
    d=$(canon "$1")
    for i in 1 2 3 4 5 6 7 8; do
        if [[ -f $d/atl4s.project ]]; then printf '%s' "$d"; return 0; fi
        [[ $d == / ]] && break
        d=$(dirname "$d")
    done
    return 1
}

# resolve_base — define WORKSPACE_BASE e WORKSPACE_SRC
# Prioridade: --workspace > ATL4S_WORKSPACE > configuração global > diretório atual
resolve_base() {
    if [[ -n $CLI_WORKSPACE ]]; then WORKSPACE_BASE=$(expand_tilde "$CLI_WORKSPACE"); WORKSPACE_SRC="--workspace"
    elif [[ -n ${ATL4S_WORKSPACE:-} ]]; then WORKSPACE_BASE=$(expand_tilde "$ATL4S_WORKSPACE"); WORKSPACE_SRC="ATL4S_WORKSPACE"
    elif [[ -n $WORKSPACE ]]; then WORKSPACE_BASE=$(expand_tilde "$WORKSPACE"); WORKSPACE_SRC="configuração global"
    else WORKSPACE_BASE=$PWD; WORKSPACE_SRC="diretório atual"
    fi
    WORKSPACE_BASE=$(canon "$WORKSPACE_BASE")
}

# resolve_project NOME  (NOME pode ser vazio)
# Define PROJECT_ROOT, PROJECT_REAL, PROJECT_MODE (project|workspace|legacy|auto), PROJECT_LABEL
resolve_project() {
    local name=${1:-} root auto legacy

    if [[ -n $CLI_PROJECT ]]; then
        root=$(canon "$(expand_tilde "$CLI_PROJECT")")
        [[ -d $root ]] || die "Projeto não encontrado: $root. Crie com: atl4sdns init $CLI_PROJECT"
        if [[ ! -f $root/atl4s.project ]]; then
            die "O diretório não é um projeto ATL4S (falta atl4s.project): $root
       Para adotá-lo sem alterar nada existente: atl4sdns init $root"
        fi
        PROJECT_ROOT=$root PROJECT_MODE=project
    elif [[ -n $name ]]; then
        validate_project_name "$name" || die "Nome de projeto inválido: '$name' (use letras, números, . _ - ; sem /)"
        resolve_base
        root="$WORKSPACE_BASE/$name"
        legacy=""
        if [[ -n $LEGACY_ALVOS_DIR && ( $CLI_LEGACY == 1 || $WORKSPACE_SRC == "diretório atual" ) ]]; then
            legacy="$(canon "$LEGACY_ALVOS_DIR")/$name"
        fi
        if [[ $CLI_LEGACY == 1 ]]; then
            [[ -n $legacy && -d $legacy ]] || die "Modo legado: diretório não existe (${legacy:-LEGACY_ALVOS_DIR não definido})"
            PROJECT_ROOT=$legacy PROJECT_MODE=legacy
        elif [[ -f $root/atl4s.project ]]; then
            PROJECT_ROOT=$root PROJECT_MODE=workspace
        elif [[ -n $legacy && -d $legacy ]]; then
            PROJECT_ROOT=$legacy PROJECT_MODE=legacy
            warn "Modo LEGADO: usando $legacy (estrutura antiga). Para migrar sem perder nada: atl4sdns init $legacy"
        else
            die "Projeto '$name' não encontrado em $WORKSPACE_BASE (origem: $WORKSPACE_SRC).
       Crie com: atl4sdns init $name    |    ou aponte com --project DIR / --workspace DIR"
        fi
    elif auto=$(find_marker_up "$PWD"); then
        PROJECT_ROOT=$auto PROJECT_MODE=auto
    else
        die "Nenhum projeto informado. Use: atl4sdns NOME | --project DIR | --workspace DIR NOME | (dentro de um projeto, com atl4s.project)"
    fi

    PROJECT_REAL=$(canon "$PROJECT_ROOT")
    PROJECT_LABEL=$(basename "$PROJECT_ROOT")
    if [[ $PROJECT_MODE != legacy ]]; then
        local nm sch
        nm=$(meta_get "$PROJECT_ROOT/atl4s.project" PROJECT_NAME)
        sch=$(meta_get "$PROJECT_ROOT/atl4s.project" PROJECT_SCHEMA)
        [[ -n $nm ]]  || nm=$(meta_get "$PROJECT_ROOT/atl4s.project" name)        # marcador antigo do ATL4SAPP
        [[ -n $sch ]] || sch=$(meta_get "$PROJECT_ROOT/atl4s.project" schema)
        [[ -n $nm ]] && PROJECT_LABEL=$nm
        if [[ -n $sch ]] && ((sch > ATL4S_PROJECT_SCHEMA)); then
            die "Projeto criado por versão mais nova do ATL4S (schema $sch > $ATL4S_PROJECT_SCHEMA). Atualize: atl4sdns --update"
        fi
    fi
}

# assert_inside CAMINHO — recusa caminhos que (via symlink ou ..) escapam do projeto
assert_inside() {
    local p
    p=$(canon "$1")
    if [[ $p != "$PROJECT_REAL" && $p != "$PROJECT_REAL"/* ]]; then
        die "Caminho fora do projeto (possível symlink/traversal): $1 -> $p"
    fi
}

# ---------------------------------------------------------------- init
cmd_init() {
    local arg=${1:-} dir name d f created=0
    [[ -n $arg ]] || die "Uso: atl4sdns init NOME_OU_CAMINHO [-d dominio ...]" 2

    if [[ $arg == */* || $arg == .* || $arg == '~'* ]]; then
        dir=$(canon "$(expand_tilde "$arg")")
        name=$(basename "$dir")
    else
        resolve_base
        mkdir -p "$WORKSPACE_BASE"
        dir="$WORKSPACE_BASE/$arg"
        name=$arg
    fi
    validate_project_name "$name" || die "Nome de projeto inválido: '$name'"
    is_profile "$name" && die "Nome reservado (perfil): $name"
    is_subcommand "$name" && die "Nome reservado (subcomando): $name"

    if [[ -f $dir/atl4s.project ]]; then info "Projeto já existe — completando estrutura (nada é sobrescrito): $dir"; fi
    mkdir -p "$dir"
    PROJECT_ROOT=$dir PROJECT_REAL=$(canon "$dir")
    for d in config inputs apps reports dns history; do mkdir -p "$dir/$d"; done

    if [[ ! -f $dir/atl4s.project ]]; then
        {
            printf '# ATL4S — marcador de projeto. Não apague: é ele que identifica a raiz.\n'
            printf 'PROJECT_SCHEMA=%s\n' "$ATL4S_PROJECT_SCHEMA"
            printf 'PROJECT_NAME=%s\n' "$name"
            printf 'PROJECT_CREATED=%s\n' "$(iso_utc)"
            printf 'PROJECT_CREATED_BY=atl4sdns %s\n' "$ATL4SDNS_VERSION"
            printf '# DEFAULT_PROFILE=normal\n'
        } >"$dir/atl4s.project"
        created=1
    fi

    if [[ ! -f $dir/config/atl4sdns.conf ]]; then
        cat >"$dir/config/atl4sdns.conf" <<'EOF'
# Configuração DESTE projeto (vence ~/.atl4sdns e a instalação; perde para a linha de comando).
# Formato CHAVE=valor — o arquivo nunca é executado. Tokens: ${PROJECT_ROOT} ${HOME}
#
# DEFAULT_PROFILE=normal
# THREADS_HTTPX=50
# RATE_DNS=200          # consultas DNS/s (0 = sem limite) — respeite o escopo do programa
# RATE_HTTP=50          # requisições HTTP/s (0 = sem limite)
# TOOL_TIMEOUT=1800
# TIMEOUT_AMASS=600
# JOBS=2                # domínios em paralelo (1-8)
# HTTPX_PARAMS=-silent -follow-redirects -title -status-code -tech-detect
#
# Arquivos opcionais reconhecidos nesta pasta:
#   resolvers.txt             resolvers só deste projeto
#   subfinder-provider.yaml   chaves de API do subfinder (-pc)
#   amass.yaml                configuração do amass (-config)
EOF
    fi
    if [[ ! -f $dir/inputs/targets.txt ]]; then
        {
            printf '# Domínios-raiz do escopo, um por linha. Linhas com # são comentários.\n'
            for d in "${CLI_DOMAINS[@]}"; do printf '%s\n' "$d"; done
        } >"$dir/inputs/targets.txt"
    fi
    if [[ ! -f $dir/inputs/exclude.txt ]]; then
        cat >"$dir/inputs/exclude.txt" <<'EOF'
# FORA DE ESCOPO. Hosts aqui nunca são resolvidos nem sondados.
#   host.exato.com     exclui só esse host
#   *.interno.com      exclui qualquer subdomínio de interno.com (não o próprio)
EOF
    fi
    if [[ ! -f $dir/inputs/seeds.txt ]]; then
        printf '# Hosts já conhecidos (opcional). São re-validados e usados como sementes de permutação.\n' >"$dir/inputs/seeds.txt"
    fi
    if [[ ! -f $dir/apps/README.txt ]]; then
        printf 'Reservado ao ATL4SAPP (descoberta de aplicações). O ATL4SDNS não grava aqui.\n' >"$dir/apps/README.txt"
    fi

    printf '\n%sProjeto pronto:%s %s\n\n' "$C_BOLD" "$C_RESET" "$dir"
    printf '  %s/\n' "$dir"
    printf '  ├── atl4s.project\n  ├── config/     configuração do projeto\n  ├── inputs/     targets.txt  exclude.txt  seeds.txt\n'
    printf '  ├── dns/        resultados versionados (runs/ + latest)\n  ├── apps/       reservado ao ATL4SAPP\n  ├── reports/    exportações\n  └── history/    histórico e auditoria\n\n'
    printf 'Próximos passos:\n  1. edite %s/inputs/targets.txt\n  2. cd %s && atl4sdns            # detecção automática do projeto\n     ou: atl4sdns --project %s deep\n  3. depois, no MESMO projeto: atl4sapp --project %s   (ou rode ambos: atl4sdns --then-app)\n\n' "$dir" "$dir" "$dir" "$dir"
    ((created)) || true
}

# ---------------------------------------------------------------- alvos
# collect_targets  -> TARGETS[]
collect_targets() {
    local -a raw=()
    local d src="" f
    local -A seen=()
    TARGETS=()

    if ((${#CLI_DOMAINS[@]})); then
        raw=("${CLI_DOMAINS[@]}") src="linha de comando (-d)"
        if [[ $PROJECT_MODE != legacy && ! -f $PROJECT_ROOT/inputs/targets.txt ]]; then   # projeto criado por outro módulo (ex.: ATL4SAPP)
            mkdir -p "$PROJECT_ROOT/inputs" && { printf '# Domínios-raiz do escopo, um por linha.\n'; printf '%s\n' "${CLI_DOMAINS[@]}"; } >"$PROJECT_ROOT/inputs/targets.txt" \
                && info "inputs/targets.txt criado com os domínios informados em -d"
        fi
    else
        if [[ -n ${CLI_OVR[TARGET_FILE]:-} ]]; then f=${CLI_OVR[TARGET_FILE]}
        elif [[ -f $PROJECT_ROOT/inputs/targets.txt ]]; then f=$PROJECT_ROOT/inputs/targets.txt
        elif [[ $PROJECT_MODE == legacy && -f $PROJECT_ROOT/targets.txt ]]; then f=$PROJECT_ROOT/targets.txt
        else f=$PROJECT_ROOT/inputs/targets.txt
        fi
        if [[ ! -f $f ]]; then
            err "Arquivo de alvos não encontrado: $f"
            printf '       Crie-o (um domínio por linha) ou use: atl4sdns --project %s -d dominio.com  (funciona também em projeto criado pelo ATL4SAPP)\n' "$PROJECT_ROOT" >&2
            exit 1
        fi
        mapfile -t raw <"$f"
        src=$f
    fi

    for d in "${raw[@]}"; do
        d=${d%%#*}
        d=${d//[[:space:]]/}
        d=${d,,}
        d=${d#*://}
        d=${d%%[/:]*}
        [[ -n $d ]] || continue
        if ! validate_domain "$d"; then warn "Target inválido ignorado: $d"; continue; fi
        if [[ -n ${seen[$d]:-} ]]; then continue; fi
        seen[$d]=1
        TARGETS+=("$d")
    done
    if ((${#TARGETS[@]} == 0)); then die "Nenhum target válido em: $src"; fi
    TARGETS_SRC=$src
}

# ---------------------------------------------------------------- runs
# make_run_dir DOMINIO -> RUN_DIR, RUN_ID  (mkdir atômico: nunca reutiliza um run)
make_run_dir() {
    local d=$1 base n=1 id=$EXEC_ID
    base="$PROJECT_ROOT/dns/$d"
    assert_inside "$base/runs"
    mkdir -p "$base/runs"
    assert_inside "$base/runs"
    until mkdir "$base/runs/$id" 2>/dev/null; do
        n=$((n + 1))
        id="${EXEC_ID}-$n"
        if ((n > 50)); then die "Não foi possível criar um run exclusivo em $base/runs"; fi
    done
    RUN_ID=$id
    RUN_DIR="$base/runs/$id"
    mkdir -p "$RUN_DIR/raw" "$RUN_DIR/logs"
}

# find_baseline DOMINIO RUN_ID_ATUAL -> BASELINE_DIR / BASELINE_KIND
# Runs completos mais recentes e anteriores ao atual; senão parciais; senão v1.0.
find_baseline() {
    local d=$1 cur=$2 r st partial="" id runs
    runs="$PROJECT_ROOT/dns/$d/runs"
    BASELINE_DIR="" BASELINE_KIND=""
    if [[ -d $runs ]]; then
        while IFS= read -r id; do
            [[ $id < $cur ]] || continue
            r="$runs/$id"
            st=$(meta_get "$r/run.meta" STATUS)
            case $st in
                complete) BASELINE_DIR=$r BASELINE_KIND=complete; return 0 ;;
                partial) [[ -n $partial ]] || partial=$r ;;
            esac
        done < <(find "$runs" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | LC_ALL=C sort -r)
    fi
    if [[ -n $partial ]]; then BASELINE_DIR=$partial BASELINE_KIND=partial; return 0; fi
    # importa resultados da v1.0 (apps/<dominio>) como baseline, se existirem
    if [[ -s $PROJECT_ROOT/apps/$d/valid.txt && -s $PROJECT_ROOT/apps/$d/subs.txt ]]; then
        BASELINE_DIR="$PROJECT_ROOT/apps/$d" BASELINE_KIND=legacy-v1.0
    fi
    return 0
}

# baseline_file TIPO(subs|valid|alive) -> caminho de arquivo ordenado/limpo (ou /dev/null)
baseline_file() {
    local kind=$1 f out
    [[ -n $BASELINE_DIR ]] || { echo /dev/null; return 0; }
    case $kind in
        subs) f=$BASELINE_DIR/subs.txt ;;
        valid) f=$BASELINE_DIR/valid.txt ;;
        alive) f=$BASELINE_DIR/alive-urls.txt ;;
    esac
    if [[ $kind == alive && ! -s $f && -s $BASELINE_DIR/alive.txt ]]; then
        out="$RUN_DIR/.baseline-alive"
        awk '{ sub(/\/+$/, "", $1); print $1 }' "$BASELINE_DIR/alive.txt" | sort_u >"$out"
        echo "$out"; return 0
    fi
    [[ -s $f ]] && echo "$f" || echo /dev/null
}

# update_latest DOMINIO RUN_ID — symlink relativo, troca atômica; nunca toca em diretório real
update_latest() {
    local d=$1 id=$2 link="$PROJECT_ROOT/dns/$1/latest" tmp
    if [[ -e $link && ! -L $link ]]; then
        warn "dns/$d/latest existe e não é um symlink — não alterado"
        return 0
    fi
    tmp="$PROJECT_ROOT/dns/$d/.latest.$$"
    ln -sfn "runs/$id" "$tmp"
    mv -Tf "$tmp" "$link"
}

# with_project_lock FUNÇÃO... — exclusão mútua para atualizações do projeto
with_project_lock() {
    local lock="$PROJECT_ROOT/history/.lock" rc=0
    mkdir -p "$PROJECT_ROOT/history"
    if command -v flock >/dev/null 2>&1; then
        exec 9>"$lock"
        if ! flock -w 120 9; then warn "Não foi possível obter o lock do projeto em 120s — prosseguindo sem lock"; fi
        "$@" || rc=$?
        exec 9>&-
    else
        "$@" || rc=$?
    fi
    return "$rc"
}
