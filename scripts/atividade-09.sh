#!/usr/bin/env bash
set -Eeuo pipefail

mkdir -p evidencias
exec > >(tee evidencias/atividade-09.log) 2>&1
namespace=ufla-shop
deployment=ufla-shop

section() { printf '\n===== %s =====\n' "$1"; }
recover() {
  kubectl -n "$namespace" rollout undo deployment/"$deployment"
  kubectl -n "$namespace" rollout status deployment/"$deployment" --timeout=120s
}

section "CLUSTER KIND: 1 CONTROL PLANE E 2 WORKERS"
kubectl get nodes -o wide

section "DEPLOYMENT: 3 REPLICAS E SERVICE CLUSTERIP"
kubectl apply -k k8s
kubectl -n "$namespace" rollout status deployment/"$deployment" --timeout=120s
kubectl -n "$namespace" get deployment,service,pods -o wide

section "RECONCILIACAO: APAGAR UM POD"
pods_antes=$(kubectl -n "$namespace" get pods -l app=ufla-shop -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
pod_antigo=$(printf '%s\n' "$pods_antes" | head -n 1)
inicio=$(date +%s%3N)
echo "pod_apagado=$pod_antigo"
kubectl -n "$namespace" delete pod "$pod_antigo" --wait=false
pod_novo=""
for _ in $(seq 1 120); do
  pods_agora=$(kubectl -n "$namespace" get pods -l app=ufla-shop --field-selector=status.phase=Running \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
  pod_novo=""
  while IFS= read -r candidato; do
    if [[ -n "$candidato" ]] && ! grep -qx "$candidato" <<< "$pods_antes"; then
      pod_novo="$candidato"
      break
    fi
  done <<< "$pods_agora"
  replicas_prontas=$(kubectl -n "$namespace" get deployment "$deployment" -o jsonpath='{.status.readyReplicas}')
  [[ -n "$pod_novo" && "$replicas_prontas" == "3" ]] && break
  sleep 1
done
fim=$(date +%s%3N)
echo "pod_novo=$pod_novo"
echo "tempo_reconciliacao_ms=$((fim - inicio))"
kubectl -n "$namespace" get pods -o wide

section "ESCALA PARA 6 REPLICAS E DISTRIBUICAO DO SCHEDULER"
kubectl -n "$namespace" scale deployment/"$deployment" --replicas=6
kubectl -n "$namespace" rollout status deployment/"$deployment" --timeout=120s
kubectl -n "$namespace" get pods -l app=ufla-shop -o custom-columns=POD:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName

section "ROLLOUT V2"
kubectl -n "$namespace" patch deployment "$deployment" --type=strategic -p \
  '{"spec":{"template":{"spec":{"containers":[{"name":"api","image":"ufla-shop:sha-atividade-09-v2","env":[{"name":"APP_VERSION","value":"v2"}]}]}}}}'
kubectl -n "$namespace" rollout status deployment/"$deployment" --timeout=120s
kubectl -n "$namespace" rollout history deployment/"$deployment"
kubectl -n "$namespace" get pods -l app=ufla-shop -o custom-columns=POD:.metadata.name,IMAGE:.spec.containers[0].image,NODE:.spec.nodeName

section "ROLLOUT UNDO"
kubectl -n "$namespace" rollout undo deployment/"$deployment"
kubectl -n "$namespace" rollout status deployment/"$deployment" --timeout=120s
kubectl -n "$namespace" get deployment "$deployment" -o jsonpath='imagem={.spec.template.spec.containers[0].image}{"\n"}'

section "DEPURACAO 1: IMAGEM INEXISTENTE"
kubectl -n "$namespace" set image deployment/"$deployment" api=ufla-shop:sha-nao-existe
kubectl -n "$namespace" rollout status deployment/"$deployment" --timeout=25s || true
echo "STATUS:"
kubectl -n "$namespace" get pods -l app=ufla-shop
echo "COMANDO QUE REVELOU A CAUSA: kubectl describe pod"
pod_falha=$(kubectl -n "$namespace" get pods -l app=ufla-shop --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1:].metadata.name}')
kubectl -n "$namespace" describe pod "$pod_falha" | tail -n 35
echo "CORRECAO: rollout undo para restaurar a tag imutavel existente"
recover

section "DEPURACAO 2: COMANDO INVALIDO"
kubectl -n "$namespace" patch deployment "$deployment" --type=strategic -p \
  '{"spec":{"template":{"spec":{"containers":[{"name":"api","command":["/bin/sh","-c","exec comando-que-nao-existe"]}]}}}}'
kubectl -n "$namespace" rollout status deployment/"$deployment" --timeout=25s || true
echo "STATUS:"
kubectl -n "$namespace" get pods -l app=ufla-shop
echo "COMANDO QUE REVELOU A CAUSA: kubectl logs"
pod_falha=$(kubectl -n "$namespace" get pods -l app=ufla-shop --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1:].metadata.name}')
kubectl -n "$namespace" logs "$pod_falha" || true
echo "CORRECAO: rollout undo para restaurar o CMD da imagem"
recover

section "DEPURACAO 3: SELETOR NAO CASA"
echo "STATUS: Deployment rejeitado pela API; nenhum recurso invalido e criado"
echo "COMANDO QUE REVELOU A CAUSA: kubectl apply -f k8s/debug/selector-mismatch.yaml"
if kubectl apply -f k8s/debug/selector-mismatch.yaml; then
  echo "ERRO: o manifesto invalido foi aceito" >&2
  exit 1
else
  echo "CORRECAO: spec.selector.matchLabels deve ser igual a spec.template.metadata.labels"
fi

section "ESTADO FINAL SAUDAVEL"
kubectl -n "$namespace" get deployment,service,pods -o wide
