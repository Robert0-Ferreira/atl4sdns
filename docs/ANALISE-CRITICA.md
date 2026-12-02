# ATL4SDNS — Análise crítica da v1.0

## Limitações e riscos encontrados
| Área | Problema na v1.0 | Decisão na v1.1 |
|---|---|---|
| Caminhos | `~/hacking/alvos` fixo; impossível ter dois clientes em pastas diferentes | Conceito de **projeto** (`--project`, `--workspace`, `ATL4S_WORKSPACE`, config global, diretório atual, auto-detecção de `atl4s.project`). Legado só como compatibilidade, nunca presumido |
| Histórico | Cada execução sobrescrevia `apps/<dominio>`; "novos" só existia em memória do último run | **Runs versionados** (`runs/<id>/`, nunca sobrescritos) + `latest/` + `history/assets-history.json` |
| Forense | Impossível provar o que foi encontrado em uma data | `--preserve`: manifesto SHA256, cadeia entre runs, arquivos somente leitura, `audit.log` append-only, `verify` |
| Segurança | Parâmetros e config chegavam a `eval`/`source`; hosts vindos da internet iam para comandos | Parser de config por whitelist (nunca executa), tokenizador sem shell, denylist de flags (`-o`, `-config`, `-d`, ...), execução sem shell, hosts normalizados por tokenização, `assert_inside` contra traversal/symlink, config recusada se gravável por outros |
| Escopo | Nenhuma exclusão (risco de testar host fora do escopo) | `inputs/exclude.txt` (exato ou `*.sub.dominio`) aplicado em todas as saídas |
| Resiliência | Falha de uma ferramenta podia abortar tudo | Cada ferramenta tem timeout, rc e log próprios; falha → run `partial`; mínimo exigido: dnsx, httpx, jq + 1 fonte |
| Conflitos | `httpx` do Python mascarava o da ProjectDiscovery | Resolução por **identidade** (help contém "projectdiscovery"), mensagem clara, `--check` mostra CONFLITO |
| Performance | Resolução sempre via dnsx; permutações ilimitadas em memória; 1 domínio por vez | Limite por linhas com SIGPIPE, sementes limitadas, resolução em massa via shuffledns+massdns (≥20k), `--jobs 1-8`, rate limits, `nice`, `sort -S` |
| Qualidade dos dados | Wildcard DNS inflava o inventário | Passada dedicada `dnsx -wd` com *fail-open* e registro do que foi removido |
| UX | Saída longa, sem resumo executivo | Cabeçalho, progresso com heartbeat, resumo no formato do projeto + tabela por domínio |
| Manutenção | Sem validação de versão | `--check` (mínimos por ferramenta), `--install-deps` em user-space, `--update` |

## Gargalos remanescentes (honestos)
- Amass e permutações dominam o tempo; o limite `PERMUTATION_LIMIT` troca cobertura por tempo.
- `httpx` roda após o DNS inteiro (não há streaming entre estágios).
- A detecção de wildcard depende do `dnsx -wd`; em versões sem a flag o filtro é ignorado (avisado).
- Hashes SHA256 provam integridade, **não** autoria/data (não há assinatura/timestamp externo).
