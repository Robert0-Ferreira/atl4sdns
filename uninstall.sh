#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — uninstall.sh
# Remove /opt/atl4sdns e o symlink /usr/local/bin/atl4sdns.
# Uso: sudo ./uninstall.sh [--prefix DIR] [--bin-dir DIR] [--purge] [-y]
#   --purge  também remove ~/.atl4sdns (logs, resolvers, config do usuário)
# Seus projetos (workspace) NUNCA são removidos.
# =====================================================================
set -euo pipefail

PREFIX="/opt/atl4sdns"
BIN_DIR="/usr/local/bin"
PURGE=false
ASSUME_YES=false

die() { printf '[ERRO] %s\n' "$1" >&2; exit 1; }
ok()  { printf '[INF] %s\n' "$1"; }

while (($#)); do
    case $1 in
        --prefix)  [[ $# -ge 2 ]] || die "--prefix requer um valor"; PREFIX=$2; shift 2 ;;
        --bin-dir) [[ $# -ge 2 ]] || die "--bin-dir requer um valor"; BIN_DIR=$2; shift 2 ;;
        --purge)   PURGE=true; shift ;;
        -y | --yes) ASSUME_YES=true; shift ;;
        -h | --help) sed -n '2,8p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) die "Opção desconhecida: $1" ;;
    esac
done

if ((EUID != 0)); then
    command -v sudo >/dev/null 2>&1 || die "Execute como root (sudo ./uninstall.sh)."
    args=(--prefix "$PREFIX" --bin-dir "$BIN_DIR")
    $PURGE && args+=(--purge)
    $ASSUME_YES && args+=(--yes)
    # preserva o usuário original para --purge
    exec sudo -- env ATL4SDNS_REAL_USER="${USER:-}" bash "${BASH_SOURCE[0]}" "${args[@]}"
fi

[[ -n $PREFIX && $PREFIX != "/" ]] || die "Prefixo inválido: '$PREFIX'"

if ! $ASSUME_YES; then
    read -r -p "Remover $PREFIX e $BIN_DIR/atl4sdns? [s/N] " ans
    [[ ${ans,,} == s* || ${ans,,} == y* ]] || { echo "Cancelado."; exit 0; }
fi

LINK="$BIN_DIR/atl4sdns"
if [[ -L $LINK ]]; then
    target=$(readlink -f -- "$LINK" || true)
    if [[ $target == "$PREFIX"/* ]]; then rm -f "$LINK"; ok "Symlink removido: $LINK"
    else ok "Symlink $LINK não aponta para $PREFIX — mantido."; fi
elif [[ -e $LINK ]]; then
    ok "$LINK existe mas não é um symlink — mantido."
fi

if [[ -d $PREFIX ]]; then
    [[ -f $PREFIX/bin/atl4sdns ]] || die "$PREFIX não parece uma instalação do ATL4SDNS — nada removido."
    rm -rf -- "$PREFIX"
    ok "Removido: $PREFIX"
else
    ok "Nada a remover em $PREFIX"
fi
rm -rf -- "$PREFIX.bak" 2>/dev/null || true

if $PURGE; then
    user=${SUDO_USER:-${ATL4SDNS_REAL_USER:-}}
    if [[ -n $user ]]; then
        home=$(getent passwd "$user" | cut -d: -f6)
        if [[ -n $home && -d $home/.atl4sdns ]]; then
            rm -rf -- "$home/.atl4sdns"
            ok "Removido: $home/.atl4sdns"
        fi
    else
        ok "Usuário original não identificado; remova ~/.atl4sdns manualmente."
    fi
fi
ok "Desinstalação concluída."
