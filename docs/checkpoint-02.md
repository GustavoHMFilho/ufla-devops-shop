# Checkpoint 2 — Implantação exclusivamente por GitOps

**Aluno:** Gustavo Henrique Moraes Filho — branch `checkpoint-02`

A aplicação é empacotada num **chart Helm próprio** e implantada pelo **ArgoCD**, que lê este repositório. Produção só muda por commit:
- uma alteração manual no cluster é desfeita pelo `selfHeal`;
- o rollback é um `git revert`.

Tudo roda num cluster kind real dentro do GitHub Actions, pelo workflow `.github/workflows/checkpoint-02.yml`. As saídas abaixo foram copiadas do run verde [47036738369](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47036738369) (commit `14988e1`). O log completo está no artifact `evidencias-checkpoint-02-<sha>`.

## Como está organizado

```
charts/ufla-shop/                 chart proprio
  Chart.yaml
  values.yaml                     base (imagem, recursos, probes, postgres)
  values-staging.yaml             1 replica, recursos menores, staging.loja.local, segredo selado de staging
  values-production.yaml          HPA 2-6, loja.local, segredo selado de production
  templates/                      Deployment, Service, Ingress, HPA, ConfigMap,
                                  StatefulSet+Service do PostgreSQL, SealedSecret
gitops/
  applications/ufla-shop-staging.yaml      Application -> namespace staging
  applications/ufla-shop-production.yaml   Application -> namespace production
  sealed-secrets/pub-cert.pem              certificado PUBLICO para selar offline
  kind-config.yaml
scripts/checkpoint-02.sh          roteiro de provas executado pelo workflow
```

**Imagem:** as duas Applications usam o **mesmo artefato imutável** que o pipeline do checkpoint 1 publicou no GHCR, `ghcr.io/gustavohmfilho/ufla-devops-shop:sha-284ed72`. Promover é mudar a tag no Git; nada é reconstruído.

**Fluxo do workflow:**
1. confere que a chave privada (secret do repo) forma par com o certificado público;
2. roda `helm lint` e `helm template` nos dois ambientes;
3. sobe o kind e instala ingress-nginx, metrics-server, Sealed Secrets e ArgoCD;
4. aplica as duas `Application` (o único `kubectl apply` da aplicação);
5. a partir daí, tudo vem do Git.

## 1. Chart próprio com `values` por ambiente

O chart renderiza 7 objetos em staging e 8 em produção (o HPA existe só em produção):

```
staging:    ConfigMap, Deployment, Ingress, SealedSecret, 2 Service, StatefulSet
production: ConfigMap, Deployment, HorizontalPodAutoscaler, Ingress, SealedSecret, 2 Service, StatefulSet
```

No cluster, as diferenças entre ambientes vêm **só** dos arquivos de values:

```
NS           REPLICAS   IMAGEM                                                CPU_REQ   MEM_LIM
production   2          ghcr.io/gustavohmfilho/ufla-devops-shop:sha-284ed72   100m      256Mi
staging      1          ghcr.io/gustavohmfilho/ufla-devops-shop:sha-284ed72   50m       192Mi
NS           HOST                 ENDERECO
production   loja.local           localhost
staging      staging.loja.local   localhost
http://staging.loja.local/api/info -> {"versao":"v1-staging","banco":"postgresql",...}
http://loja.local/api/info         -> {"versao":"v1","banco":"postgresql",...}
```

O Deployment leva a anotação `checksum/config`, o hash do ConfigMap renderizado. Assim, uma mudança de configuração no Git força o rollout dos pods.

## 2. Duas Applications no ArgoCD com `prune` e `selfHeal`

```
APP                    SYNC     HEALTH    REVISAO                                    NAMESPACE    VALUES
ufla-shop-production   Synced   Healthy   14988e158edebeb240d0caec81e625df789aa193   production   values-production.yaml
ufla-shop-staging      Synced   Healthy   14988e158edebeb240d0caec81e625df789aa193   staging      values-staging.yaml
--- syncPolicy (igual nas duas)
{"prune":true,"selfHeal":true}
```

As duas apontam para o mesmo chart, `charts/ufla-shop` na branch `checkpoint-02`, e mudam só o `valueFiles` e o namespace de destino.

- `prune: true` apaga do cluster o que saiu do Git.
- `selfHeal: true` desfaz o que foi mudado fora do Git.
- `CreateNamespace=true` faz o ArgoCD criar o namespace, então nenhum `kubectl create ns` manual é necessário.

## 3. Segredo selado no repositório

A senha do PostgreSQL de cada ambiente está no Git **só cifrada**. Ela foi selada com o certificado público `gitops/sealed-secrets/pub-cert.pem`, em escopo *strict*: o selo de `production/ufla-shop-secret` não abre em `staging`, nem com outro nome.

```
--- no Git so existe o valor cifrado:
charts/ufla-shop/values-production.yaml:    POSTGRES_PASSWORD: AgDAP8gyD4shmPvC6+lPT11whOkFbQ4hMeQ4tgQ+urilbyl...
charts/ufla-shop/values-staging.yaml:       POSTGRES_PASSWORD: AgCIeDO4NUmNu7xA5K4ZU0FlmTDNTRW2EWX1v9nnHKevVYqNXB...
--- nenhum Secret em texto aberto versionado:
ok: nenhum
--- o controller abriu o selo dentro do cluster:
NS           NOME               SINCRONIZADO
production   ufla-shop-secret   True
staging      ufla-shop-secret   True
POSTGRES_PASSWORD:  32 bytes
dono do Secret: SealedSecret/ufla-shop-secret
--- e a API usa o banco com essa senha:
{"status":"ok","banco":"ok","cache":"ok"}
```

**Onde fica a chave privada:** a chave foi gerada na minha máquina e **nunca entrou no Git**. Ela está no secret `SEALED_SECRETS_KEY` do repositório.

O cluster do CI é efêmero. Antes de instalar o controller, o workflow cria a chave em `kube-system` com o rótulo `sealedsecrets.bitnami.com/sealed-secrets-key=active`. O controller adota essa chave em vez de gerar outra, e por isso os selos versionados abrem nesse cluster. O primeiro passo do job confere que a chave e o certificado formam par.

## 4. Prova de self-heal

Foram feitas três alterações manuais, e o ArgoCD desfez as três em segundos, sem nenhum commit:

```
[04:42:03] $ kubectl -n staging scale deployment ufla-shop --replicas=4
[ufla-shop] spec.replicas logo apos o comando: 4
[04:42:05] spec.replicas em staging: 1 (o Git diz 1)

[04:42:05] $ kubectl -n production patch configmap ufla-shop-config ... APP_VERSION=alterado-a-mao
APP_VERSION logo apos o comando: alterado-a-mao
[04:42:08] APP_VERSION no ConfigMap de production: v1 (o Git diz v1)

[04:42:08] $ kubectl -n production delete configmap ufla-shop-config
CONFIGMAP          CRIADO                 APP_VERSION
ufla-shop-config   2026-12-03T04:42:12Z   v1          <- recriado pelo ArgoCD
```

Os eventos da Application mostram o ciclo detectar → sincronizar:

```
04:42:08Z   ResourceUpdated      Updated sync status: Synced -> OutOfSync
04:42:12Z   OperationStarted     Initiated automated sync to '14988e158edebeb240d0caec81e625df789aa193'
04:42:12Z   OperationCompleted   Partial sync operation to 14988e1... succeeded
04:42:12Z   ResourceUpdated      Updated sync status: OutOfSync -> Synced
```

Isso cumpre o requisito "alterar produção só é possível via commit": quem mexer direto com `kubectl` perde a alteração em segundos.

O `Degraded` momentâneo nos eventos de produção vem do HPA no primeiro minuto, antes de o metrics-server ter as primeiras amostras de CPU. Depois disso, a aplicação volta a ficar `Healthy` sozinha.

## 5. Mudança em produção por commit e rollback por `git revert`

O roteiro do workflow faz **commits reais** nesta branch. Não usa `kubectl` em nenhum momento: o ArgoCD vê a nova revisão e aplica.

**Promoção (commit `ca67a60`):**

```
-  versao: "v1"
+  versao: "v2"
[04:42:24] push ca67a606... -- nenhum kubectl, so o commit
[04:42:34] ufla-shop-production: Synced Healthy ca67a606...
[04:42:39] http://loja.local/api/info -> {"versao":"v2",...,"instancia":"ufla-shop-bc7ffb896-zhwgn"}
```

**Rollback (commit `e9400c2`, `git revert ca67a60`):**

```
[04:42:41] push e9400c26... (git revert ca67a606...)
[04:43:07] ufla-shop-production: Synced Healthy e9400c26...
[04:43:07] http://loja.local/api/info -> {"versao":"v1",...,"instancia":"ufla-shop-679c4896d4-6vxhb"}

--- historico do Git (o rollback ficou registrado)
e9400c2 Revert "feat(production): promover APP_VERSION v2 via GitOps" [skip ci]
ca67a60 feat(production): promover APP_VERSION v2 via GitOps [skip ci]
14988e1 ci: workflow do checkpoint 02 (kind + Sealed Secrets + ArgoCD + provas)

--- historico de syncs do ArgoCD em production
id=0  revisao=14988e1...  em=2026-12-03T04:41:37Z
id=1  revisao=ca67a60...  em=2026-12-03T04:42:25Z
id=2  revisao=e9400c2...  em=2026-12-03T04:42:42Z
--- o arquivo voltou exatamente ao estado de antes
(sem diferenca entre 14988e1 e e9400c2)
```

O rollback levou cerca de **26 s** do push até a produção servir `v1` de novo.

Os pods voltaram para o **mesmo ReplicaSet** de antes (`ufla-shop-679c4896d4-*`). O manifesto renderizado é idêntico ao original, então o Kubernetes reaproveitou o template anterior. Isso mostra que o estado do cluster é função do commit.

Os dois commits (`ca67a60` e `e9400c2`) estão no histórico desta branch como registro auditável. Eles foram feitos pelo `github-actions[bot]` durante o run.

### Por que `git revert` e não `kubectl rollout undo`

No checkpoint 1, o rollback era `kubectl rollout undo`: ele muda o cluster, mas o Git continua dizendo "v2". Com ArgoCD e `selfHeal`, um `rollout undo` seria desfeito em segundos, porque o Git é a fonte da verdade.

O rollback correto é um commit que desfaz o anterior. Ele fica no histórico com autor e motivo, passa por revisão como qualquer mudança, e pode ele mesmo ser revertido.

## Como reproduzir

1. Rode `Actions → Checkpoint 02 - GitOps com ArgoCD → Run workflow`. Precisa do secret `SEALED_SECRETS_KEY`.
2. Para selar um segredo novo, sem precisar do cluster, use o comando de `gitops/README.md`:

```bash
kubectl -n production create secret generic ufla-shop-secret \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -hex 16)" --dry-run=client -o yaml \
| kubeseal --cert gitops/sealed-secrets/pub-cert.pem -o yaml
```

## Limitações conhecidas

- `targetRevision: checkpoint-02` aponta para a branch de entrega. Num repositório real, as Applications seguiriam a `main`, com staging e produção promovidos por PR.
- O cluster é efêmero (CI). Num cluster persistente, o ArgoCD e o Sealed Secrets seriam instalados uma vez. O bootstrap das Applications também poderia ser um *app-of-apps*.
- O ingress-nginx usado no kind teve que ser fixado no nó com `ingress-ready` (mesmo problema e mesma solução documentados na Atividade 10).
