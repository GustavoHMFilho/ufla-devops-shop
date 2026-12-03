# Atividade 8 — Pipeline seguro

O workflow `.github/workflows/atividade-08.yml` adiciona gates bloqueantes ao pipeline do Checkpoint 1:

- Gitleaks examina todo o histórico Git;
- SonarCloud aguarda o quality gate sobre código novo;
- Trivy bloqueia vulnerabilidades `HIGH` e `CRITICAL` com correção disponível;
- Syft gera `sbom.spdx.json`, publicado como artifact;
- a imagem só é publicada no GHCR depois da aprovação de todos os gates.

## Prova da CVE plantada

A primeira versão da branch inclui intencionalmente `requests==2.19.1`. O link da execução bloqueada será registrado aqui antes da correção.

- Execução bloqueada: PENDENTE
- Correção: atualização para uma versão sem a CVE conhecida.

O SonarCloud usa o segredo `SONAR_TOKEN`, o projeto `GustavoHMFilho_ufla-devops-shop` e a organização `gustavohmfilho`.
