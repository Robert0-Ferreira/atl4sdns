# Roadmap v1.2
- Integração direta com ATL4SAPP: leitura de `all-alive.txt` e `history/` por contrato JSON versionado (`schema`).
- Timestamp/assinatura externa (minisign/OpenTimestamps) do manifesto `--preserve`.
- Streaming dnsx → httpx (menos latência) e retomada (`--resume`) de runs interrompidos.
- Detecção de *takeover* (CNAME pendente) como achado separado.
- Diffs semânticos web (mudança de título/tech/status) e alertas (webhook).
- Sincronização de resolvers validados por projeto; cache de ASN/CDN.
- Testes automatizados com bats + binários reais em CI.
- Compatibilidade macOS (BSD `stat/sort/date`).
