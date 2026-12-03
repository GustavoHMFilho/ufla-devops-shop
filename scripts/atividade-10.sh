#!/usr/bin/env bash
# Roteiro da Atividade 10 -- roda no GitHub Actions depois de o kind subir.
# Tudo o que aparece aqui vai para evidencias/atividade-10.log (artifact).
set -Eeuo pipefail

mkdir -p evidencias
exec > >(tee evidencias/atividade-10.log) 2>&1
ns=ufla-shop
URL=http://loja.local

section() { printf '\n===== %s =====\n' "$1"; }
agora() { date -u +%H:%M:%S; }

section "CLUSTER"
kubectl get nodes -o wide

section "1. SECRET (CRIADO NO CLUSTER, FORA DO GIT) + CONFIGMAP"
kubectl apply -f k8s/namespace.yaml
kubectl -n "$ns" create secret generic ufla-shop-secret \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -hex 16)" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -k k8s
kubectl -n "$ns" get configmap ufla-shop-config -o yaml | sed -n '/^data:/,/^kind:/p'
echo "--- Secret: so as chaves (o valor nunca aparece no log)"
kubectl -n "$ns" describe secret ufla-shop-secret | sed -n '/^Data/,$p'

section "AGUARDANDO POSTGRES E API"
kubectl -n "$ns" rollout status statefulset/postgres --timeout=180s
kubectl -n "$ns" rollout status deployment/ufla-shop --timeout=180s
kubectl -n "$ns" get statefulset,deployment,service,ingress,hpa,pvc,pods -o wide

echo "--- env do container api: nenhum valor fixo, so referencias"
kubectl -n "$ns" get deployment ufla-shop \
  -o jsonpath='{range .spec.template.spec.containers[0].envFrom[*]}envFrom: {.configMapRef.name}{"\n"}{end}{range .spec.template.spec.containers[0].env[*]}{.name}: {.valueFrom.secretKeyRef.name}{.value}{"\n"}{end}'

section "3. INGRESS: loja.local -> / e /api"
kubectl -n "$ns" describe ingress ufla-shop | sed -n '/^Rules/,/^Annotations/p'
for _ in $(seq 1 60); do
  [[ "$(curl -s -o /dev/null -w '%{http_code}' "$URL/ready")" == "200" ]] && break
  sleep 2
done
echo "\$ curl -s -D - -o /dev/null $URL/   (GET; a API nao aceita HEAD)"
curl -s -D - -o /dev/null "$URL/" | head -n 4
echo "\$ curl -s $URL/api/info"
curl -s "$URL/api/info"; echo
echo "\$ curl -s $URL/ready"
curl -s "$URL/ready"; echo

section "2. STATEFULSET: OS DADOS SOBREVIVEM A DELETE POD"
echo "\$ curl -s -X POST $URL/api/produtos ..."
curl -s -X POST "$URL/api/produtos" -H 'Content-Type: application/json' \
  -d '{"nome":"Prova de persistencia k8s","preco":9.9,"estoque":1}'; echo
echo "--- PVC e pod ANTES"
kubectl -n "$ns" get pvc dados-postgres-0 -o custom-columns=PVC:.metadata.name,UID:.metadata.uid,STATUS:.status.phase,VOLUME:.spec.volumeName,CAP:.status.capacity.storage
kubectl -n "$ns" get pod postgres-0 -o custom-columns=POD:.metadata.name,UID:.metadata.uid,NODE:.spec.nodeName
echo "\$ kubectl -n $ns delete pod postgres-0"
kubectl -n "$ns" delete pod postgres-0
kubectl -n "$ns" wait --for=condition=Ready pod/postgres-0 --timeout=180s
echo "--- PVC e pod DEPOIS (pod novo, mesmo PVC)"
kubectl -n "$ns" get pvc dados-postgres-0 -o custom-columns=PVC:.metadata.name,UID:.metadata.uid,STATUS:.status.phase,VOLUME:.spec.volumeName,CAP:.status.capacity.storage
kubectl -n "$ns" get pod postgres-0 -o custom-columns=POD:.metadata.name,UID:.metadata.uid,NODE:.spec.nodeName
for _ in $(seq 1 60); do
  [[ "$(curl -s -o /dev/null -w '%{http_code}' "$URL/ready")" == "200" ]] && break
  sleep 2
done
echo "\$ curl -s '$URL/api/busca?q=persistencia'"
curl -s "$URL/api/busca?q=persistencia"; echo

section "4. PROBES"
kubectl -n "$ns" get deployment ufla-shop -o jsonpath='{range .spec.template.spec.containers[0]}startup:   {.startupProbe}{"\n"}readiness: {.readinessProbe}{"\n"}liveness:  {.livenessProbe}{"\n"}{end}'
pod_api=$(kubectl -n "$ns" get pods -l app=ufla-shop -o jsonpath='{.items[0].metadata.name}')
kubectl -n "$ns" describe pod "$pod_api" | grep -E '^\s+(Liveness|Readiness|Startup):'

section "5. REQUESTS, LIMITS E CLASSE DE QoS"
kubectl -n "$ns" get pods -o custom-columns='POD:.metadata.name,CPU_REQ:.spec.containers[*].resources.requests.cpu,CPU_LIM:.spec.containers[*].resources.limits.cpu,MEM_REQ:.spec.containers[*].resources.requests.memory,MEM_LIM:.spec.containers[*].resources.limits.memory,QOS:.status.qosClass'

section "6. HPA EM ACAO"
echo "esperando o metrics-server ter numeros de CPU..."
for _ in $(seq 1 60); do
  kubectl -n "$ns" get hpa ufla-shop -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}' 2>/dev/null | grep -q '[0-9]' && break
  sleep 5
done
kubectl -n "$ns" get hpa ufla-shop
kubectl top pods -n "$ns" || true

# observa o HPA durante a carga e a volta, com horario em cada linha
( kubectl -n "$ns" get hpa ufla-shop -w --no-headers 2>/dev/null \
    | while IFS= read -r linha; do echo "[hpa $(agora)] $linha"; done ) &
watch_pid=$!

echo "[$(agora)] \$ hey -z 60s -c 50 $URL/api/produtos"
hey -z 60s -c 50 "$URL/api/produtos" | sed -n '1,/Latency distribution/p'
echo "[$(agora)] carga encerrada"
kubectl -n "$ns" get pods -l app=ufla-shop -o wide

echo "[$(agora)] aguardando o HPA voltar para minReplicas..."
for _ in $(seq 1 60); do
  atual=$(kubectl -n "$ns" get hpa ufla-shop -o jsonpath='{.status.currentReplicas}')
  [[ "$atual" == "2" ]] && break
  sleep 5
done
sleep 5
kill "$watch_pid" 2>/dev/null || true
echo "[$(agora)] replicas finais: $(kubectl -n "$ns" get hpa ufla-shop -o jsonpath='{.status.currentReplicas}')"
kubectl -n "$ns" describe hpa ufla-shop | sed -n '/^Events/,$p'

section "ESTADO FINAL"
kubectl -n "$ns" get all,ingress,pvc,configmap,secret
