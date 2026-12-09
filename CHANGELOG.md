# Changelog

## 1.7 — wordlist de permutação: termos do setor habitacional/financeiro
- **`corp-env.txt` ganhou ~28 termos do setor de habitação/financiamento/seguros** (habitacional, portalhabitacional, financiamento, fgts, consorcio, carta-credito, minhacasaminhavida, imoveis, simuladorhabitacional, seguros, previdencia, corretor, etc.) — ajuda a achar subdomínios de negócio como `portalhabitacional.<alvo>`, que o conjunto genérico anterior não cobria.
- Sem mudança de comportamento além da wordlist.

## 1.6 — wordlist de permutação em português
- **`corp-env.txt` (usada pelo AlterX para gerar permutações de subdomínio) ganhou ~65 termos organizacionais em português**: financeiro, jurídico, rh, comercial, vendas, atendimento, clientes, fornecedores, licitações, ouvidoria, investidores/ri, carreiras, trabalheconosco, imprensa, loja/ecommerce, boleto/2via/extrato/fatura, painel, filial/unidades/agências, e siglas de estado (sp, rj, mg, ba, pr, rs...). Ajuda a achar subdomínios como `financeiro.empresa.com.br`, `painel.empresa.com.br` ou `filial-sp.empresa.com.br` em alvos brasileiros, que antes só tinham cobertura em inglês (dev, staging, api...).
- Sem mudança de comportamento além da wordlist: `--corp-env-wordlist ARQUIVO` continua disponível para substituí-la por completo.

## 1.5 — hosts sem web, portas alternativas e nomes de certificados
- **Resolvem DNS mas não respondem web**: lista em `noweb.txt`/`noweb-details.txt` por run e `all-noweb.txt` no projeto (com IPs e CNAMEs), e aparece no resumo final. Antes esses hosts sumiam do relatório.
- **2ª chance em portas alternativas** (`PROBE_NOWEB_PORTS`, padrão `8080,8443,8000,8008,8888,9000,9443`): só para os hosts sem web em 80/443. O que responder entra em `all-alive.txt` (ex.: `https://host:8443`) e segue para o ATL4SAPP. Vazio desliga.
- **Nomes de certificados TLS** (`PROBE_TLS_NAMES=true`, httpx `-tls-grab`): SAN/CN do domínio-alvo em `tls-names.txt`; os que ainda não são subdomínios conhecidos em `tls-new.txt` e `all-tls-new.txt`. Use `--seeds all-tls-new.txt` para resolvê-los no próximo run.

## 1.4 — HTTP e HTTPS testados separadamente
- O httpx passa a rodar com `-nf` (`PROBE_BOTH_SCHEMES=true`, padrão): cada host é sondado em **HTTP e HTTPS** e os dois endpoints entram em `all-alive.txt`, em vez de só o HTTPS quando ele responde. Evita perder o caso em que HTTP e HTTPS levam a sites diferentes. Desative com `PROBE_BOTH_SCHEMES=false`.
- Resumo final: "Endpoints web ativos (HTTP/HTTPS)". O ATL4SAPP (1.6) mostra os dois esquemas lado a lado no mapa do site e sinaliza divergências.

## 1.3 — projeto compartilhado com o ATL4SAPP e banner da suíte
- **Mesmo projeto, em sequência**: `atl4sdns` e `atl4sapp` usam a mesma pasta de projeto (`atl4s.project`, `inputs/`, `config/`, `history/`, `reports/`). O ATL4SDNS grava `all-alive.txt` na raiz e o ATL4SAPP lê esse arquivo sem configuração; `inputs/exclude.txt` vale para os dois.
- **`--then-app`**: ao terminar a varredura DNS/HTTP, roda o ATL4SAPP no mesmo projeto com o mesmo perfil (`atl4sdns --then-app`). Sem `--then-app`, o resumo final mostra o comando do próximo passo.
- Funciona em projeto criado pelo ATL4SAPP (`atl4sapp init`): o marcador `atl4s.project` antigo (`schema=`, `name=`…) é aceito sem avisos, e `inputs/targets.txt` é criado automaticamente a partir de `-d`.
- **Banner no formato da suíte** (igual ao ATL4SAPP/ATL4SVULN): orbe + logo ATL4S + escudo + tag do módulo, cor `ATL4S_COLOR` (DNS = 39), impresso em sequência. **Sem animação por padrão** (`ANIMATION=false`); `--animation` revela o banner linha a linha. Removidos `planet.txt`/`planet-frames.txt`.

## 1.2 — identidade visual da suíte
**Novo**
- Banner atualizado: abaixo do planeta animado, bloco **ATL4S** (ANSI Shadow) + `SECURITY SUITE` + linha de escudo `◉──────🛡──────◉` + tag do módulo (**A T L 4 S D N S · DNS Recon Framework**).
- Cor do banner por módulo via `ATL4S_COLOR` (DNS = cian / `38;5;39`).

Sem mudanças funcionais; apenas identidade visual.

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
