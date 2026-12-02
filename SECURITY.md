# Política de segurança
## Uso responsável
O ATL4SDNS gera tráfego contra os alvos informados. Use somente com autorização expressa.
## Reportar vulnerabilidades
Abra um *Security Advisory* privado no GitHub (aba **Security → Report a vulnerability**) em vez de uma issue pública. Inclua versão, comando e passos para reproduzir.
## Modelo de segurança
Sem `eval`/`source`; configuração por whitelist (nunca executada); parâmetros sem shell com denylist de flags; hosts externos normalizados; caminhos verificados contra traversal/symlink; configs graváveis por outros são ignoradas.
