# ATL4SDNS — Atlas DNS Recon

> Módulo DNS da suíte **ATL4S**. Responde: **quais hosts existem? quais resolvem DNS? quais respondem HTTP?**
> Não executa crawlers nem scanners de vulnerabilidade.

![bash](https://img.shields.io/badge/bash-%E2%89%A5%204.4-blue) ![version](https://img.shields.io/badge/version-1.7-informational)

**Novo na v1.7:** a wordlist de permutação (`corp-env.txt`) ganhou termos do setor de habitação/financiamento/seguros (portalhabitacional, fgts, consorcio, minhacasaminhavida, simuladorhabitacional...) — ajuda a achar subdomínios de negócio que o conjunto genérico anterior não cobria. **v1.6:** a wordlist de permutação de subdomínios (`corp-env.txt`, usada pelo AlterX) ganhou termos organizacionais em português — financeiro, painel, ouvidoria, licitações, trabalheconosco, siglas de estado etc. — para alvos brasileiros. **v1.5:** lista os hosts que resolvem DNS mas não respondem web (`all-noweb.txt`), tenta portas alternativas e lê os nomes dos certificados TLS (`all-tls-new.txt`). **v1.4:** HTTP e HTTPS são testados separadamente (`PROBE_BOTH_SCHEMES=true`, httpx `-nf`) e os dois endpoints entram em `all-alive.txt`. **v1.3:** projeto compartilhado com o ATL4SAPP e `--then-app`.

Orquestra Subfinder, Assetfinder, Amass, DNSGen, AlterX, ShuffleDNS/MassDNS, DNSX e HTTPX com **projetos**, **histórico versionado de execuções**, comparação de "novos ativos" entre runs, **modo forense** e exportação JSON/CSV/HTML.

> ⚠️ Use **somente** em alvos que você tem autorização explícita para testar (bug bounty, contrato, ativos próprios).

## Destaques
- **Projetos** em qualquer pasta: `--project`, `--workspace`, `ATL4S_WORKSPACE`, pasta atual (auto-detecção de `atl4s.project`).
- **Runs versionados** (`runs/AAAA-MM-DD_HH-MM-SS/`, nunca sobrescritos) + `latest/`.
- **Novos ativos** desde o run anterior (`new-subs/valid/alive.txt`) e `history/assets-history.json`.
- **`--preserve`**: manifesto SHA256 encadeado, arquivos somente leitura, `audit.log`, `atl4sdns verify`.
- **Segurança**: sem `eval`/`source`; config por whitelist; flags perigosas bloqueadas; anti path-traversal.
- **Resiliente**: falha de uma ferramenta opcional vira run `partial`, não aborta.
- `--check`, `--install-deps` (user-space), `--update`; detecção de conflito do `httpx` do Python.

## Usar junto com o ATL4SAPP (mesmo projeto)
Os dois módulos compartilham a pasta do projeto e rodam em sequência:
```bash
atl4sdns init acme -d acme.com --workspace ~/hacking/alvos     # (ou: atl4sapp init acme ...)
cd ~/hacking/alvos/acme
atl4sdns normal                    # hosts, DNS e HTTP  -> all-alive.txt
atl4sapp --profile normal          # URLs, JS, APIs e mapa do site (lê all-alive.txt)
# ou tudo de uma vez:
atl4sdns normal --then-app
```
`inputs/exclude.txt` (hosts fora de escopo) é respeitado pelos dois. Um projeto criado pelo ATL4SAPP também funciona: `atl4sdns --project DIR -d acme.com`.

## Instalação
```bash
sudo apt install -y git curl jq make gcc python3 python3-venv pipx golang-go seclists
git clone https://github.com/Robert0-Ferreira/atl4sdns.git
cd atl4sdns
sudo ./install.sh            # /opt/atl4sdns + /usr/local/bin/atl4sdns
atl4sdns --install-deps      # ferramentas em ~/.atl4sdns/bin (sem root)
atl4sdns --check
atl4sdns --update-resolvers
```
Atualizar: `git pull && sudo ./install.sh` (ou `atl4sdns --update`). Remover: `sudo /opt/atl4sdns/uninstall.sh [--purge]`.

## Uso rápido
```bash
atl4sdns init acme -d acme.com
cd acme && atl4sdns deep --html --csv --json
atl4sdns history
atl4sdns --preserve && atl4sdns verify dns/acme.com/latest
```
```
================================================
PROJETO: acme
Subdomínios encontrados: 512
Hosts válidos DNS: 376
Hosts Web ativos: 214
Novos ativos desde o último run: 27
Tempo total: 14m22s
================================================
```

## Perfis
| Perfil | Etapas |
|---|---|
| `light` | subfinder, assetfinder, dnsx, httpx |
| `normal` | + amass passivo, dnsgen, alterx |
| `aggressive` | + brute force DNS (shuffledns, 5k) |
| `deep` | + wordlist 20k, coleta TLS |

## Documentação
- [Manual do usuário (PDF)](docs/ATL4SDNS_Manual_v1.7.pdf)
- [Análise crítica da v1.0](docs/ANALISE-CRITICA.md) · [Arquitetura](docs/ARQUITETURA.md)
- [CHANGELOG](CHANGELOG.md) · [ROADMAP](ROADMAP.md) · [SECURITY](SECURITY.md)

## Status e limites conhecidos
Desenvolvido e testado com ferramentas simuladas; valide em ambiente real com `atl4sdns --check` e um alvo seu. Amass 4.x e 5.x têm linhas de comando diferentes — ajuste `AMASS_PARAMS` se necessário. O manifesto do `--preserve` prova integridade, não data/autoria.
