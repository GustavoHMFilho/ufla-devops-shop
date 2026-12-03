# Checkpoint 1 — CI/CD, staging e rollback

Um `git push` na branch `checkpoint-01` dispara `.github/workflows/checkpoint-01.yml` sem intervenção manual.

Fluxo: testes → versão imutável `sha-<commit>` → build único → publicação no GHCR → promoção do mesmo artefato para staging → rollback automático.

A implantação usa `RollingUpdate`, padrão do Deployment Kubernetes. O job cria uma revisão baseline, promove a versão candidata e executa `kubectl rollout undo --to-revision=<baseline>`. O resultado é gravado no artifact `rollback-evidence-<commit>` por 30 dias.

Trecho esperado da evidência:

```text
candidate_version=sha-<commit>
rollback_version=baseline
rollback_verified=true
```

O banco usa SQLite por padrão. A alteração de `APP_VERSION` é compatível entre versões e não exige migração. Para futuras mudanças de esquema, deve-se aplicar o padrão expand/contract para manter rollback compatível.
