# Atividade 12 — Painel, alerta e incidente

**Aluno:** Gustavo Henrique Moraes Filho — branch `atividade-12`

O workflow `.github/workflows/atividade-12.yml` faz tudo num kind real no GitHub Actions:

1. roda lint e testes, incluindo 6 testes novos das métricas;
2. constrói a imagem instrumentada;
3. instala o **kube-prometheus-stack** (chart 94.4.1, operator v0.95.2);
4. implanta a loja pelo chart, que agora traz ServiceMonitor, regras de alerta e o painel;
5. executa um incidente simulado.

As saídas abaixo são do run verde [47039655400](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47039655400). O log completo está no artifact `evidencias-atividade-12-<sha>`.

| Entregável | Onde |
|---|---|
| Métricas RED na API | `app/metricas.py`, `tests/test_metricas.py` |
| kube-prometheus-stack | `observabilidade/kube-prometheus-stack-values.yaml` |
| Painel dos golden signals | `charts/ufla-shop/dashboards/golden-signals.json` + `templates/dashboard.yaml` |
| Alerta de erro 5xx | `charts/ufla-shop/templates/prometheusrule.yaml` + rota no Alertmanager + `observabilidade/receptor-alertas.yaml` |
| Runbook do alerta | [`docs/runbook-erros-5xx.md`](runbook-erros-5xx.md) |
| **Postmortem** | [`docs/postmortem-2026-12-03-erros-5xx.md`](postmortem-2026-12-03-erros-5xx.md) |

## 1. Métricas RED na API

`app/metricas.py` liga um middleware no FastAPI e publica `GET /metrics` com o `prometheus-client`.

| RED | Métrica | Rótulos |
|---|---|---|
| **R**ate | `http_requests_total` (counter) | `method`, `route`, `status` |
| **E**rrors | o mesmo counter com `status=~"5.."` | |
| **D**uration | `http_request_duration_seconds` (histograma, 5 ms a 5 s) | `method`, `route` |
| saturação | `http_requests_in_progress` (gauge) | |
| versão | `ufla_shop_build_info{versao}` | |

Três decisões de projeto, cada uma coberta por teste:
- **`route` é o molde da rota** (`/api/produtos/{produto_id}`), não a URL. Um rótulo por id de produto ou de carrinho explodiria a cardinalidade. URL desconhecida vira `nao_mapeada`.
- **A própria `/metrics` não entra na conta.** O scrape a cada 15 s diluiria a taxa de erro.
- **Exceção sem resposta conta como 500**, porque o status começa em 500 no `finally`.

```
$ curl -s http://loja.local/metrics
# TYPE http_requests_total counter
http_requests_total{method="GET",route="/api/produtos",status="200"} 1.0
# TYPE http_request_duration_seconds histogram
http_request_duration_seconds_count{method="GET",route="/api/produtos"} 1.0
http_request_duration_seconds_sum{method="GET",route="/api/produtos"} 0.008443628000009085
http_requests_in_progress 0.0
ufla_shop_build_info{versao="a12-e0d95f7"} 1.0
```

## 2. kube-prometheus-stack

O stack foi instalado com Helm em `monitoring`. Ele enxerga ServiceMonitor e PrometheusRule de qualquer namespace (`*SelectorNilUsesHelmValues: false`). O scrape e a avaliação de regras são feitos a cada 15 s.

Os componentes do control-plane que o kind não expõe (etcd, scheduler, controller-manager, kube-proxy) foram desligados, porque só gerariam alertas falsos.

```
kube-prometheus-stack  monitoring  deployed  kube-prometheus-stack-94.4.1  v0.95.2
alertmanager-kube-prometheus-stack-alertmanager-0    2/2  Running
kube-prometheus-stack-grafana-...                    3/3  Running
kube-prometheus-stack-kube-state-metrics-...         1/1  Running
kube-prometheus-stack-operator-...                   1/1  Running
kube-prometheus-stack-prometheus-node-exporter (x3)  1/1  Running
prometheus-kube-prometheus-stack-prometheus-0        2/2  Running
--- o Prometheus esta raspando a loja (ServiceMonitor ufla-shop):
ufla-shop  http://10.244.2.10:8000/metrics  health=up
ufla-shop  http://10.244.1.9:8000/metrics   health=up
```

ServiceMonitor, PrometheusRule e painel **são do chart da aplicação**: observabilidade é versionada junto com o código. Os templates só são gerados quando o cluster tem as CRDs do Prometheus Operator (`.Capabilities.APIVersions.Has`). Assim, o mesmo chart continua funcionando no ArgoCD do Checkpoint 2.

## 3. Painel dos golden signals

O painel *ufla-shop — Golden signals* é provisionado pelo ConfigMap `ufla-shop-dashboard` (rótulo `grafana_dashboard=1`, lido pelo sidecar do Grafana).

| Golden signal | Painéis |
|---|---|
| **Tráfego** | stat req/s; série *Tráfego por status* |
| **Erros** | stat % 5xx; série *Taxa de erro 5xx* com a linha do limiar de 5%; *Erros 5xx por rota* |
| **Latência** | stat p95; série p50/p95/p99 do histograma |
| **Saturação** | stat CPU (% do limit); série CPU e memória (% do limit); requisições em andamento e réplicas |
| (alerta) | stat *Alerta 5xx* (OK/FIRING) + anotação vermelha no período em que o alerta estava disparado |

As probes `/health` e `/ready` ficam fora de todos os painéis de tráfego e de erro.

**Durante o incidente:** 33,3% de erro, alerta FIRING, latência e saturação normais.

![Painel durante o incidente](img/atividade-12/painel-durante-incidente.png)

**Depois da mitigação:** a faixa vermelha marca quando o alerta esteve disparado, e o erro volta a 0%.

![Painel depois do incidente](img/atividade-12/painel-depois-incidente.png)

## 4. Alerta de erro 5xx

```
regra  ufla_shop:http_requests:rate2m     = sum by (namespace) (rate(http_requests_total{route!~"/health|/ready"}[2m]))
regra  ufla_shop:http_errors_5xx:rate2m   = sum by (namespace) (rate(http_requests_total{route!~"/health|/ready",status=~"5.."}[2m]))
regra  ufla_shop:http_errors_5xx:ratio2m  = ufla_shop:http_errors_5xx:rate2m / ufla_shop:http_requests:rate2m
ALERTA UflaShopErros5xxAltos  for=60s  severity=critical
  expr: ufla_shop:http_errors_5xx:ratio2m > 0.05 and ufla_shop:http_requests:rate2m > 0.5
ALERTA UflaShopLatenciaAlta   for=300s severity=warning
  expr: ufla_shop:http_latency_p95:2m > 0.5
```

Por que esses números:
- **5%** separa ruído de usuário real recebendo erro.
- **`for: 1m`** evita acordar alguém por um pico de 10 s.
- **tráfego mínimo de 0,5 req/s** evita alarme por "2 erros em 3 requisições" de madrugada.
- **Janela de 2 min** é longa o bastante para ter amostras e curta o bastante para detectar em menos de 2 min.

O alerta leva `summary` com o valor (`28.2% das respostas...`), `description` apontando os painéis e `runbook_url`.

No Alertmanager, a rota `servico="ufla-shop"` leva o alerta ao receiver **`plantao-loja`**, um webhook. Para provar a entrega, o receptor é um pod que imprime o que recebe:

```
[05:10:34] NOTIFICACAO FIRING   UflaShopErros5xxAltos ns=production severity=critical inicio=2026-12-03T05:10:24.805Z | ufla-shop: 28.2% das respostas com erro 5xx em production
[05:13:34] NOTIFICACAO RESOLVED UflaShopErros5xxAltos ns=production severity=critical fim=2026-12-03T05:13:09.805Z
```

![Alertmanager com o alerta no receiver plantao-loja](img/atividade-12/alertmanager-firing.png)

## 5. Incidente simulado e postmortem

O roteiro roda nesta ordem:
1. mantém ~40 req/s em `/api/produtos`;
2. depois de 2 min, injeta ~20 req/s em `/api/erro`, a rota que a aplicação traz para simular falha;
3. espera o alerta disparar;
4. mitiga;
5. espera o alerta resolver.

O roteiro grava cada mudança de estado do alerta:

```
INICIO_INCIDENTE=2026-12-03T05:08:47Z
[alerta 05:09:28] UflaShopErros5xxAltos: inactive -> pending  (taxa 5xx 2m: 11.9%)
[alerta 05:10:28] UflaShopErros5xxAltos: pending -> firing   (taxa 5xx 2m: 28.2%)
MITIGACAO=2026-12-03T05:11:21Z
[alerta 05:13:13] UflaShopErros5xxAltos: firing -> inactive  (taxa 5xx 2m: 2.0%)

deteccao (injecao -> alerta firing): 101s
duracao do impacto (injecao -> mitigacao): 154s
requisicoes de usuario na janela:  14867
respostas 5xx na janela:           3091   (todas em route=/api/erro)
pico da taxa de erro (2m):         33.6%
p95 (todas as rotas) no pico:      5 ms
```

O **postmortem** ([`docs/postmortem-2026-12-03-erros-5xx.md`](postmortem-2026-12-03-erros-5xx.md)) é sem culpados e traz:
- impacto medido;
- linha do tempo em UTC e em Brasília;
- 5 porquês;
- o que funcionou, o que não funcionou e onde tivemos sorte;
- **7 ações com tipo, responsável, prazo e critério de "pronto"**.
