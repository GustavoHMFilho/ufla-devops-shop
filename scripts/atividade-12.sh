#!/usr/bin/env bash
# Roteiro da Atividade 12 -- roda no GitHub Actions com kind + kube-prometheus-stack
# + a loja implantada pelo chart. Tudo vai para evidencias/atividade-12.log,
# os prints para docs/img/atividade-12/ e os horarios do incidente para
# evidencias/incidente.env (usados no postmortem).
set -Eeuo pipefail

mkdir -p evidencias docs/img/atividade-12
exec > >(tee evidencias/atividade-12.log) 2>&1

NS=production
URL=http://loja.local
PROM=http://localhost:9090
AM=http://localhost:9093
GRAF=http://localhost:3000
ALERTA=UflaShopErros5xxAltos
SEM_PROBES='route!~"/health|/ready"'
IMG=docs/img/atividade-12
MARCOS=evidencias/incidente.env
: > "$MARCOS"

section() { printf '\n===== %s =====\n' "$1"; }
agora() { date -u +%H:%M:%S; }
marco() { echo "$1=$(date -u +%Y-%m-%dT%H:%M:%SZ)" | tee -a "$MARCOS"; }
pq() {  # consulta instantanea no Prometheus; imprime "valor" ou "rotulos valor"
  curl -s --get "$PROM/api/v1/query" --data-urlencode "query=$1" ${2:+--data-urlencode "time=$2"} \
    | jq -r '.data.result[] | ((.metric | to_entries | map("\(.key)=\(.value)") | join(",")) + "  " + .value[1])'
}
estado_alerta() {
  curl -s "$PROM/api/v1/alerts" | jq -r --arg a "$ALERTA" --arg ns "$NS" \
    '[.data.alerts[] | select(.labels.alertname==$a and .labels.namespace==$ns) | .state] | first // "inactive"'
}
taxa() { pq "ufla_shop:http_errors_5xx:ratio2m{namespace=\"$NS\"}" | awk '{printf "%.1f%%", $2*100}'; }
foto() {  # foto <url> <arquivo> <largura,altura>
  google-chrome --headless=new --no-sandbox --disable-gpu --hide-scrollbars \
    --window-size="$3" --virtual-time-budget=30000 --screenshot="$2" "$1" >/dev/null 2>&1 || true
  ls -l "$2" | awk '{print "print salvo:", $NF, $5, "bytes"}'
}
PAINEL="$GRAF/d/ufla-golden-signals/ufla-shop-golden-signals?orgId=1&var-namespace=$NS&from=now-15m&to=now&kiosk"

for svc in "kube-prometheus-stack-prometheus 9090:9090" "kube-prometheus-stack-alertmanager 9093:9093" \
           "kube-prometheus-stack-grafana 3000:80"; do
  # shellcheck disable=SC2086
  set -- $svc
  kubectl -n monitoring port-forward "svc/$1" "$2" >/dev/null 2>&1 &
done
sleep 5

section "1. METRICAS RED NA API (GET /metrics)"
curl -s "$URL/api/produtos" >/dev/null; curl -s "$URL/api/erro" >/dev/null || true
curl -s "$URL/metrics" | grep -E '^(# (HELP|TYPE) http_|http_requests_total|http_request_duration_seconds_(count|sum)|http_requests_in_progress|ufla_shop_build_info)' \
  | grep -vE 'route="/(health|ready)"' | head -n 30 || true

section "2. KUBE-PROMETHEUS-STACK"
helm -n monitoring list
kubectl -n monitoring get pods
echo "--- o Prometheus esta raspando a loja (ServiceMonitor ufla-shop):"
for _ in $(seq 1 40); do
  n=$(curl -s "$PROM/api/v1/targets?state=active" | jq '[.data.activeTargets[] | select(.labels.namespace=="production" and .labels.service=="ufla-shop" and .health=="up")] | length')
  [[ "$n" -ge 2 ]] && break
  sleep 5
done
curl -s "$PROM/api/v1/targets?state=active" | jq -r '.data.activeTargets[] | select(.labels.service=="ufla-shop")
  | "\(.labels.job)  \(.scrapeUrl)  health=\(.health)  ultimo_scrape=\(.lastScrape)"'

section "3. PAINEL DOS GOLDEN SIGNALS NO GRAFANA"
for _ in $(seq 1 40); do
  curl -s "$GRAF/api/dashboards/uid/ufla-golden-signals" | jq -e '.dashboard.uid' >/dev/null 2>&1 && break
  sleep 5
done
curl -s "$GRAF/api/dashboards/uid/ufla-golden-signals" \
  | jq -r '"painel: \(.dashboard.title)  (uid \(.dashboard.uid), provisionado pelo ConfigMap ufla-shop-dashboard)",
           (.dashboard.panels[] | "  - [\(.type)] \(.title)")'

section "4. ALERTA DE ERRO 5xx (PrometheusRule)"
curl -s "$PROM/api/v1/rules" | jq -r '.data.groups[] | select(.name=="ufla-shop.red") | .rules[]
  | if .type=="alerting" then "ALERTA \(.name)  for=\(.duration)s  severity=\(.labels.severity)\n  expr: \(.query)"
    else "regra  \(.name) = \(.query)" end'
echo "--- rota no Alertmanager: servico=ufla-shop -> receiver plantao-loja (webhook)"
curl -s "$AM/api/v2/status" | jq -r '.config.original' | sed -n '/^route:/,/^receivers:/p' || true

section "5. INCIDENTE SIMULADO"
echo "[$(agora)] trafego normal: hey -z 14m -c 4 -q 10 $URL/api/produtos (~40 req/s)"
hey -z 14m -c 4 -q 10 "$URL/api/produtos" > evidencias/hey-normal.txt 2>&1 &
normal_pid=$!

# observa o alerta e a taxa de erro a cada 5 s, registrando cada mudanca de estado
(
  set +e
  anterior=""
  while true; do
    e=$(estado_alerta)
    if [[ "$e" != "$anterior" ]]; then
      echo "[alerta $(agora)] $ALERTA: ${anterior:-inicio} -> $e  (taxa 5xx 2m: $(taxa))"
      echo "ALERTA_$(echo "$e" | tr a-z A-Z)=$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$MARCOS"
      anterior=$e
    fi
    sleep 5
  done
) &
vigia_pid=$!

echo "[$(agora)] 2 min de linha de base..."
sleep 120
echo "[$(agora)] taxa de erro na linha de base: $(taxa)  | trafego: $(pq "ufla_shop:http_requests:rate2m{namespace=\"$NS\"}" | awk '{printf "%.1f req/s", $2}')"

marco INICIO_INCIDENTE
echo "[$(agora)] FALHA INJETADA: hey -z 8m -c 2 -q 10 $URL/api/erro (~20 req/s de 500)"
hey -z 8m -c 2 -q 10 "$URL/api/erro" > evidencias/hey-falha.txt 2>&1 &
falha_pid=$!

for _ in $(seq 1 72); do
  [[ "$(estado_alerta)" == "firing" ]] && break
  sleep 5
done
[[ "$(estado_alerta)" == "firing" ]] || { echo "o alerta nao disparou"; exit 1; }
sleep 30   # deixa a notificacao chegar e o painel mostrar o pico
echo "--- Alertmanager recebeu (api/v2/alerts):"
curl -s --get "$AM/api/v2/alerts" --data-urlencode "filter=alertname=\"$ALERTA\"" | jq -r '.[] | "  \(.labels.alertname) ns=\(.labels.namespace) severity=\(.labels.severity) estado=\(.status.state) receivers=\([.receivers[].name]|join(",")) inicio=\(.startsAt)\n  \(.annotations.summary)"'
echo "--- plantao (webhook) recebeu:"
kubectl -n monitoring logs deploy/receptor-alertas | grep "$ALERTA" | tail -n 3 || true
foto "$PAINEL" "$IMG/painel-durante-incidente.png" 1600,1250
foto "$AM/#/alerts?silenced=false&inhibited=false" "$IMG/alertmanager-firing.png" 1400,700
foto "$PROM/alerts?search=UflaShop" "$IMG/prometheus-alerta-firing.png" 1400,800

marco MITIGACAO
echo "[$(agora)] MITIGACAO: o trafego para a rota com defeito foi interrompido"
kill "$falha_pid" 2>/dev/null || true
wait "$falha_pid" 2>/dev/null || true
sed -n '1,/Latency distribution/p' evidencias/hey-falha.txt | head -n 8 || true

for _ in $(seq 1 72); do
  [[ "$(estado_alerta)" == "inactive" ]] && break
  sleep 5
done
[[ "$(estado_alerta)" == "inactive" ]] || { echo "o alerta nao resolveu"; exit 1; }
marco ALERTA_RESOLVIDO_CONFIRMADO
sleep 60
echo "--- plantao (webhook) recebeu o RESOLVED:"
kubectl -n monitoring logs deploy/receptor-alertas | grep "$ALERTA" | tail -n 4 || true
foto "$PAINEL" "$IMG/painel-depois-incidente.png" 1600,1250
kill "$vigia_pid" "$normal_pid" 2>/dev/null || true

section "6. NUMEROS DO INCIDENTE (para o postmortem)"
# shellcheck disable=SC1090
source <(sed 's/^/export /' "$MARCOS")
ini=$(date -d "$INICIO_INCIDENTE" +%s); fim=$(date -d "$ALERTA_RESOLVIDO_CONFIRMADO" +%s)
janela=$(( fim - ini + 30 ))
cat "$MARCOS"
echo "duracao do impacto (injecao -> mitigacao): $(( $(date -d "$MITIGACAO" +%s) - ini ))s"
echo "deteccao (injecao -> alerta firing): $(( $(date -d "$ALERTA_FIRING" +%s) - ini ))s"
echo "requisicoes de usuario na janela:  $(pq "sum(increase(http_requests_total{namespace=\"$NS\",$SEM_PROBES}[${janela}s]))" "$fim" | awk '{printf "%.0f", $NF}')"
echo "respostas 5xx na janela:           $(pq "sum(increase(http_requests_total{namespace=\"$NS\",$SEM_PROBES,status=~\"5..\"}[${janela}s]))" "$fim" | awk '{printf "%.0f", $NF}')"
echo "5xx por rota:"
pq "sum by (route) (increase(http_requests_total{namespace=\"$NS\",$SEM_PROBES,status=~\"5..\"}[${janela}s]))" "$fim" | awk '{printf "  %s  %.0f\n", $1, $2}'
echo "pico da taxa de erro (2m):         $(pq "max_over_time(ufla_shop:http_errors_5xx:ratio2m{namespace=\"$NS\"}[${janela}s])" "$fim" | awk '{printf "%.1f%%", $NF*100}')"
echo "p95 (todas as rotas) no pico:      $(pq "max_over_time(ufla_shop:http_latency_p95:2m{namespace=\"$NS\"}[${janela}s])" "$fim" | awk '{printf "%.0f ms", $NF*1000}')"
echo "--- linha do tempo do alerta (Prometheus, a cada 15 s):"
curl -s --get "$PROM/api/v1/query_range" \
  --data-urlencode "query=ufla_shop:http_errors_5xx:ratio2m{namespace=\"$NS\"}" \
  --data-urlencode "start=$(( ini - 60 ))" --data-urlencode "end=$fim" --data-urlencode "step=30" \
  | jq -r '.data.result[0].values[] | "\(.[0] | todate)  taxa 5xx = \((.[1]|tonumber)*100 | floor)%"'

section "ESTADO FINAL"
kubectl -n "$NS" get deploy,hpa,pods
echo "alerta: $(estado_alerta)"
