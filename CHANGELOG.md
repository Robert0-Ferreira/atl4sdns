# Changelog

## 1.1 — arquitetura de projetos e histórico
**Novo**
- Projetos (`init`, `--project`, `--workspace`, `ATL4S_WORKSPACE`, auto-detecção de `atl4s.project`); modo legado `~/hacking/alvos` opcional.
- Runs versionados + `latest/`; `new-*`/`gone-*` por run; `history/assets-history.json`; `first-seen.tsv`; inventário global.
- `--preserve` (SHA256, cadeia, read-only, auditoria) e `verify`.
- Exportação `--json --csv --html` (CSV com proteção contra injeção de fórmulas; HTML sem `innerHTML`, com CSP).
- `inputs/exclude.txt`, `inputs/seeds.txt`, carry-forward de sementes.
- `--check` com versões mínimas e detecção de conflito (python-httpx); `--install-deps` (9 ferramentas, user-space, validação); `--update`.
- `--jobs`, rate limits, `nice`, timeouts por ferramenta, heartbeat.
- Planeta Atlas: animação inicial + planeta estático; templates substituíveis.
- Resumo final no formato executivo.

**Segurança**: sem eval/source, parser de config por whitelist, tokenização/denylist de flags, anti-traversal, tratamento de sinais.

**Compatível**: `-d`, perfis, `--subfinder ...`, `-v/-q`; `all-alive.txt` agora contém URLs limpas (1º campo), os detalhes ficam em `all-alive-details.txt`.

## 1.0
Refatoração em CLI instalável.
