#!/usr/bin/env bash
# =====================================================================
# ATL4SDNS — install.sh
# Instala em /opt/atl4sdns e cria o symlink /usr/local/bin/atl4sdns
# Uso: sudo ./install.sh [--prefix DIR] [--bin-dir DIR]
# =====================================================================
set -euo pipefail

PREFIX="/opt/atl4sdns"
BIN_DIR="/usr/local/bin"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { printf '[ERRO] %s\n' "$1" >&2; exit 1; }
ok()  { printf '[INF] %s\n' "$1"; }

while (($#)); do
    case $1 in
        --prefix)  [[ $# -ge 2 ]] || die "--prefix requer um valor"; PREFIX=$2; shift 2 ;;
        --bin-dir) [[ $# -ge 2 ]] || die "--bin-dir requer um valor"; BIN_DIR=$2; shift 2 ;;
        -h | --help) sed -n '2,6p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) die "Opção desconhecida: $1" ;;
    esac
done

((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4))) \
    || die "Bash >= 4.4 é necessário (encontrado: $BASH_VERSION)."

# Precisa de root para /opt e /usr/local/bin
if ((EUID != 0)); then
    if command -v sudo >/dev/null 2>&1; then
        ok "Elevando privilégios com sudo..."
        exec sudo -- bash "${BASH_SOURCE[0]}" --prefix "$PREFIX" --bin-dir "$BIN_DIR"
    fi
    die "Execute como root (sudo ./install.sh)."
fi

# Sanidade do pacote de origem
for f in bin/atl4sdns lib/config.sh lib/helpers.sh lib/project.sh lib/tools.sh lib/dns.sh lib/http.sh lib/compare.sh \
    lib/run.sh lib/export.sh lib/display.sh templates/planet.txt templates/planet-frames.txt templates/report.html \
    config/atl4sdns.conf config/light.conf config/normal.conf config/aggressive.conf config/deep.conf \
    wordlists/corp-env.txt; do
    [[ -f $SRC_DIR/$f ]] || die "Arquivo ausente no pacote: $f"
done
[[ -n $PREFIX && $PREFIX != "/" ]] || die "Prefixo inválido: '$PREFIX'"

# Instalação atômica: copia para diretório temporário e troca
TMP="$PREFIX.new.$$"
trap 'rm -rf "$TMP"' EXIT
rm -rf "$TMP"
mkdir -p "$TMP"
for d in bin lib config wordlists templates; do cp -a "$SRC_DIR/$d" "$TMP/$d"; done
for f in README.md CHANGELOG.md ROADMAP.md uninstall.sh; do [[ -f $SRC_DIR/$f ]] && cp -a "$SRC_DIR/$f" "$TMP/$f"; done
[[ -d $SRC_DIR/docs ]] && cp -a "$SRC_DIR/docs" "$TMP/docs"

chown -R root:root "$TMP"
find "$TMP" -type d -exec chmod 755 {} +
find "$TMP" -type f -exec chmod 644 {} +
chmod 755 "$TMP/bin/atl4sdns"
[[ -f $TMP/uninstall.sh ]] && chmod 755 "$TMP/uninstall.sh"

if [[ -d $PREFIX ]]; then
    rm -rf "$PREFIX.bak"
    mv "$PREFIX" "$PREFIX.bak"
    ok "Instalação anterior salva em $PREFIX.bak"
fi
mv "$TMP" "$PREFIX"
trap - EXIT

mkdir -p "$BIN_DIR"
ln -sfn "$PREFIX/bin/atl4sdns" "$BIN_DIR/atl4sdns"

ok "Instalado em: $PREFIX"
ok "Comando     : $BIN_DIR/atl4sdns -> $PREFIX/bin/atl4sdns"
echo
echo "Próximos passos (como seu usuário, não root):"
echo "  atl4sdns --check              # verifica dependências"
echo "  atl4sdns --update-resolvers   # baixa resolvers (necessário p/ aggressive/deep)"
echo "  atl4sdns --help"
echo
echo "Personalizações: ~/.atl4sdns/atl4sdns.conf (global) e <projeto>/config/ (por projeto)."
echo "Crie um projeto: atl4sdns init NOME -d dominio.com"
