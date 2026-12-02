# ATL4SDNS v1.1 — projetos, histórico e modo forense

**Destaques**
- Projetos independentes de caminho fixo (`init`, `--project`, `--workspace`, `ATL4S_WORKSPACE`, auto-detecção).
- Execuções versionadas, `latest/`, comparação com o run anterior e `history/assets-history.json`.
- `--preserve` + `atl4sdns verify` (SHA256 encadeado, somente leitura, auditoria).
- Exportação `--json --csv --html`; exclusões (`inputs/exclude.txt`) e sementes (`inputs/seeds.txt`).
- `--check`, `--install-deps`, `--update`; detecção de conflito do `httpx` do Python.
- Segurança reforçada (sem eval/source, parser de config seguro, flags bloqueadas, tratamento de sinais).

**Mudança que pode quebrar:** `all-alive.txt` agora contém apenas URLs; os detalhes ficam em `all-alive-details.txt`.

**Migração da v1.0:** `atl4sdns init ~/hacking/alvos/<nome>` adota a pasta sem sobrescrever nada.

Veja o [CHANGELOG](CHANGELOG.md) e o [manual](docs/ATL4SDNS_Manual_v1.1.pdf).
