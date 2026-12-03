#!/usr/bin/env bash
# Roteiro do Checkpoint 2 -- roda no GitHub Actions depois de kind, ingress,
# metrics-server, Sealed Secrets e ArgoCD estarem de pe.
# Tudo vai para evidencias/checkpoint-02.log (artifact).
set -Eeuo pipefail

mkdir -p evidencias
exec > >(tee evidencias/checkpoint-02.log) 2>&1

BRANCH=checkpoint-02
PROD=http://loja.local
STG=http://staging.loja.local
VALORES_PROD=charts/ufla-shop/values-production.yaml

section() { printf '\n===== %s =====\n' "$1"; }
agora() { date -u +%H:%M:%S; }
refresh() { kubectl -n argocd annotate application "$1" argocd.argoproj.io/refresh=normal --overwrite >/dev/null; }
estado() {
  kubectl -n argocd get application "$1" \
    -o jsonpath='{.status.sync.status} {.status.health.status} {.status.sync.revision}'
}

# espera a Application ficar Synced + Healthy (e, se pedido, numa revisao exata)
esperar_app() {
  local app=$1 rev=${2:-} s
  for _ in $(seq 1 120); do
    s=$(estado "$app" 2>/dev/null || true)
    if [[ "$s" == "Synced Healthy "* ]] && [[ -z "$rev" || "$s" == *"$rev" ]]; then
      echo "[$(agora)] $app: $s"
      return 0
    fi
    refresh "$app"
    sleep 5
  done
  echo "[$(agora)] TIMEOUT $app: $s"
  kubectl -n argocd get application "$app" -o yaml | sed -n '/^status:/,$p' | head -n 80
  return 1
}

# espera /api/info do host devolver a versao esperada
esperar_versao() {
  local url=$1 versao=$2 r=""
  for _ in $(seq 1 90); do
    r=$(curl -s "$url/api/info" || true)
    [[ "$r" == *"\"versao\":\"$versao\""* ]] && { echo "[$(agora)] $url/api/info -> $r"; return 0; }
    sleep 2
  done
  echo "[$(agora)] versao $versao nao apareceu em $url: $r"
  return 1
}

section "0. BOOTSTRAP: as duas Applications (o unico kubectl apply do roteiro)"
kubectl apply -f gitops/applications/
esperar_app ufla-shop-staging
esperar_app ufla-shop-production
kubectl -n argocd get applications -o custom-columns='APP:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISAO:.status.sync.revision,NAMESPACE:.spec.destination.namespace,VALUES:.spec.source.helm.valueFiles[0]'
echo "--- syncPolicy (igual nas duas)"
kubectl -n argocd get application ufla-shop-production -o jsonpath='{.spec.syncPolicy.automated}{"\n"}'

section "1. CHART PROPRIO COM VALUES POR AMBIENTE"
for ns in staging production; do
  echo "--- $ns"
  kubectl -n "$ns" get deploy,statefulset,svc,ingress,hpa,sealedsecret,secret,configmap,pvc 2>/dev/null \
    | grep -v kube-root-ca
done
echo "--- diferencas entre ambientes, vindas so dos values"
kubectl get deploy -A -l app.kubernetes.io/name=ufla-shop \
  -o custom-columns='NS:.metadata.namespace,REPLICAS:.spec.replicas,IMAGEM:.spec.template.spec.containers[0].image,CPU_REQ:.spec.template.spec.containers[0].resources.requests.cpu,MEM_LIM:.spec.template.spec.containers[0].resources.limits.memory'
kubectl get ingress -A -o custom-columns='NS:.metadata.namespace,HOST:.spec.rules[0].host,ENDERECO:.status.loadBalancer.ingress[0].hostname'
esperar_versao "$STG" v1-staging
esperar_versao "$PROD" v1

section "2. SEGREDO SELADO NO REPOSITORIO"
echo "--- no Git so existe o valor cifrado (primeiros 60 caracteres):"
grep -H "POSTGRES_PASSWORD:" charts/ufla-shop/values-*.yaml | cut -c1-110
echo "--- nenhum Secret em texto aberto versionado:"
if git grep -nE '^kind: Secret[[:space:]]*$|stringData:' -- charts gitops; then echo "ACHOU SECRET ABERTO"; exit 1; else echo "ok: nenhum"; fi
echo "--- o controller abriu o selo dentro do cluster:"
kubectl get sealedsecret -A -o custom-columns='NS:.metadata.namespace,NOME:.metadata.name,SINCRONIZADO:.status.conditions[0].status'
kubectl -n production describe secret ufla-shop-secret | sed -n '/^Name:/p;/^Data/,$p'
kubectl -n production get secret ufla-shop-secret -o jsonpath='dono do Secret: {.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}{"\n"}'
echo "--- e a API usa o banco com essa senha:"
curl -s "$PROD/ready"; echo

section "3. SELF-HEAL: alteracao manual e desfeita"
echo "[$(agora)] \$ kubectl -n staging scale deployment ufla-shop --replicas=4"
kubectl -n staging scale deployment ufla-shop --replicas=4
kubectl -n staging get deployment ufla-shop -o jsonpath='[{.metadata.name}] spec.replicas logo apos o comando: {.spec.replicas}{"\n"}'
for _ in $(seq 1 60); do
  r=$(kubectl -n staging get deployment ufla-shop -o jsonpath='{.spec.replicas}')
  [[ "$r" == "1" ]] && break
  sleep 2
done
echo "[$(agora)] spec.replicas em staging: $r (o Git diz 1)"
[[ "$r" == "1" ]]

echo
echo "[$(agora)] \$ kubectl -n production patch configmap ufla-shop-config ... APP_VERSION=alterado-a-mao"
kubectl -n production patch configmap ufla-shop-config --type merge -p '{"data":{"APP_VERSION":"alterado-a-mao"}}'
kubectl -n production get configmap ufla-shop-config -o jsonpath='APP_VERSION logo apos o comando: {.data.APP_VERSION}{"\n"}'
for _ in $(seq 1 60); do
  v=$(kubectl -n production get configmap ufla-shop-config -o jsonpath='{.data.APP_VERSION}')
  [[ "$v" == "v1" ]] && break
  sleep 2
done
echo "[$(agora)] APP_VERSION no ConfigMap de production: $v (o Git diz v1)"
[[ "$v" == "v1" ]]

echo
echo "[$(agora)] \$ kubectl -n production delete configmap ufla-shop-config"
kubectl -n production delete configmap ufla-shop-config
for _ in $(seq 1 60); do
  kubectl -n production get configmap ufla-shop-config >/dev/null 2>&1 && break
  sleep 2
done
kubectl -n production get configmap ufla-shop-config -o custom-columns='CONFIGMAP:.metadata.name,CRIADO:.metadata.creationTimestamp,APP_VERSION:.data.APP_VERSION'
esperar_app ufla-shop-staging
esperar_app ufla-shop-production
esperar_versao "$PROD" v1
echo "--- o que o ArgoCD registrou (ultimas operacoes de sync automatico)"
kubectl -n argocd get application ufla-shop-production \
  -o jsonpath='{.status.operationState.phase}: {.status.operationState.message} (iniciado {.status.operationState.startedAt}){"\n"}'
kubectl -n argocd get events --field-selector involvedObject.name=ufla-shop-production \
  --sort-by=.lastTimestamp -o custom-columns='HORA:.lastTimestamp,MOTIVO:.reason,MENSAGEM:.message' | tail -n 8

section "4. MUDANCA EM PRODUCAO SO POR COMMIT"
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git fetch -q origin "$BRANCH"
git checkout -q -B "$BRANCH" "origin/$BRANCH"
BASE=$(git rev-parse HEAD)
esperar_app ufla-shop-production "$BASE"
sed -i 's/^  versao: "v1"$/  versao: "v2"/' "$VALORES_PROD"
git --no-pager diff -- "$VALORES_PROD"
git commit -q -am "feat(production): promover APP_VERSION v2 via GitOps [skip ci]"
git push -q origin "HEAD:$BRANCH"
NOVO=$(git rev-parse HEAD)
echo "[$(agora)] push $NOVO -- nenhum kubectl, so o commit"
esperar_app ufla-shop-production "$NOVO"
esperar_versao "$PROD" v2
kubectl -n production get pods -l app=ufla-shop -o custom-columns='POD:.metadata.name,INICIO:.status.startTime,CHECKSUM_CONFIG:.metadata.annotations.checksum/config'

section "5. ROLLBACK POR GIT REVERT"
git revert --no-edit HEAD
git commit -q --amend -m "Revert \"feat(production): promover APP_VERSION v2 via GitOps\" [skip ci]" \
  -m "Rollback de producao feito por git revert de $NOVO."
git push -q origin "HEAD:$BRANCH"
REVERT=$(git rev-parse HEAD)
echo "[$(agora)] push $REVERT (git revert $NOVO)"
esperar_app ufla-shop-production "$REVERT"
esperar_versao "$PROD" v1
echo "--- historico do Git (o rollback ficou registrado)"
git --no-pager log --oneline -3
echo "--- historico de syncs do ArgoCD em production (revisao do Git -> quando)"
kubectl -n argocd get application ufla-shop-production \
  -o jsonpath='{range .status.history[*]}id={.id}  revisao={.revision}  em={.deployedAt}{"\n"}{end}'
echo "--- o arquivo voltou exatamente ao estado de antes"
git --no-pager diff --stat "$BASE" "$REVERT" -- "$VALORES_PROD" && echo "(sem diferenca entre $BASE e $REVERT)"

section "ESTADO FINAL"
kubectl -n argocd get applications -o custom-columns='APP:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISAO:.status.sync.revision'
kubectl get pods -n staging -o wide
kubectl get pods -n production -o wide
