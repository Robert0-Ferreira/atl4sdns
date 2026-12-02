# ATL4SDNS v1.1 — Arquitetura

```
atl4sdns/
├── bin/atl4sdns          entrada: argumentos, projeto, fluxo, traps
├── lib/config.sh         chaves (whitelist+tipos), parser seguro, camadas
├── lib/helpers.sh        cores, log, tokenizer, exec sem shell, escopo, meta
├── lib/project.sh        projeto, init, alvos, runs, baseline, latest, lock
├── lib/tools.sh          resolução de binários, check, install-deps, update
├── lib/dns.sh            descoberta → sementes → permutações → resolução → wildcard
├── lib/http.sh           httpx → alive.jsonl / alive.txt / alive-urls.txt
├── lib/compare.sh        diffs, inventário, histórico, first-seen, manifesto, verify
├── lib/run.sh            orquestração por alvo (paralela), finalização, sinais
├── lib/export.sh         assets.json / .csv / .html
├── lib/display.sh        ajuda, planeta, animação, header, resumos
├── config/               atl4sdns.conf + light|normal|aggressive|deep.conf
├── templates/            planet.txt, planet-frames.txt, report.html
└── wordlists/corp-env.txt
```

## Projeto
```
<projeto>/
├── atl4s.project          marcador (schema, nome)
├── config/                atl4sdns.conf, <perfil>.conf, resolvers.txt, subfinder-provider.yaml, amass.yaml
├── inputs/                targets.txt, exclude.txt, seeds.txt
├── dns/<dominio>/runs/<AAAA-MM-DD_HH-MM-SS>/   (nunca sobrescrito)
├── dns/<dominio>/latest -> runs/<id>
├── apps/                  reservado ao ATL4SAPP
├── reports/<id>/ + latest
├── history/               assets-history.json, first-seen.tsv, audit.log, snapshots/
└── all-subs.txt  all-valid.txt  all-alive.txt  all-alive-details.txt
```
Resolução: 1 `--project` · 2 `--workspace` · 3 `ATL4S_WORKSPACE` · 4 `WORKSPACE` na config global · 5 diretório atual. Dentro de um projeto, `atl4s.project` é detectado (até 8 níveis acima).

## Configuração (menor → maior prioridade)
instalação → perfil → `~/.atl4sdns` → `~/.atl4sdns/profiles/<perfil>` → `atl4s.project` → `<projeto>/config/atl4sdns.conf` → `<projeto>/config/<perfil>.conf` → linha de comando. Chaves de sistema (`WORKSPACE`, `LOG_DIR`, `UPDATE_SOURCE`, ...) só valem em escopo global.

## Pipeline por alvo
1. Descoberta (subfinder, assetfinder, amass) em paralelo, cada uma com timeout.
2. Sementes = descoberta ∪ válidos do run anterior ∪ `inputs/seeds.txt`.
3. Permutações (dnsgen, alterx) limitadas por linhas.
4. Resolução (dnsx; shuffledns+massdns em massa) + brute force opcional.
5. Wildcard (`dnsx -wd`, fail-open).
6. httpx → endpoints vivos.
7. Diffs contra o baseline (último run `complete`; senão `partial`; senão importação v1.0 de `apps/<dominio>`).
8. Finalização com *lock*: `latest`, inventário global, first-seen, histórico, exportações, selagem forense.

## Segurança
Sem `eval`/`source`; config é dado. Parâmetros tokenizados sem shell, com denylist de flags que escapam do escopo. Hosts externos só entram após normalização. Caminhos verificados com `assert_inside`. `Ctrl+C`/TERM: encerra a árvore de processos (TERM → KILL) e marca runs como `interrupted`.

## Códigos de saída
0 completo/parcial · 1 falha · 2 uso/dependência · 130 interrompido.
