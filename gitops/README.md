# GitOps — como esta pasta funciona

| Caminho | Papel |
|---|---|
| `../charts/ufla-shop/` | chart Helm proprio (API + PostgreSQL + Ingress + HPA + SealedSecret) |
| `../charts/ufla-shop/values-staging.yaml` | o que muda em staging |
| `../charts/ufla-shop/values-production.yaml` | o que muda em production |
| `applications/` | as duas `Application` do ArgoCD (`prune` + `selfHeal`) |
| `sealed-secrets/pub-cert.pem` | certificado **publico** do Sealed Secrets, usado para selar offline |
| `kind-config.yaml` | cluster usado pelo workflow `checkpoint-02.yml` |

## Selar um segredo novo

```bash
kubectl -n production create secret generic ufla-shop-secret \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -hex 16)" --dry-run=client -o yaml \
| kubeseal --cert gitops/sealed-secrets/pub-cert.pem -o yaml
# copie o encryptedData para charts/ufla-shop/values-production.yaml e faca commit
```

A chave **privada** nunca entra no Git: ela fica no secret `SEALED_SECRETS_KEY`
do repositorio e o workflow a instala no controller antes de subir o ArgoCD.

## Mudar producao

So por commit. Exemplo: alterar `app.versao` em `values-production.yaml`,
commit, push. Para voltar: `git revert <commit>` e push. Qualquer `kubectl edit`
direto no cluster e desfeito pelo `selfHeal`.
