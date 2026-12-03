# SLO da ufla-devops-shop

**Serviço:** API da loja (`ufla-shop`) · **Ambientes:** production (o SLO vale aqui) e staging (mesmas regras, sem compromisso) · **Dono:** plantão da loja

## Objetivos

| SLO | SLI | Objetivo | Janela |
|---|---|---|---|
| **Disponibilidade** | fração das requisições de usuário que **não** respondem 5xx | **99,5%** | 30 dias corridos |
| **Latência** | fração das requisições de usuário respondidas em **até 250 ms** | **95%** | 30 dias corridos |

"Requisição de usuário" é toda requisição que a API atende, exceto as probes do kubelet (`/health` e `/ready`). A própria `/metrics` também não entra: o middleware não se mede (`app/metricas.py`).

**Por que 99,5% e não 99,9%:**
- 99,5% são **3 h 36 min** de erro por mês. 99,9% seriam 43 min.
- A plataforma é um único nó, com um único PostgreSQL sem réplica, e não tem plantão 24×7. Prometer 99,9% seria prometer o que a arquitetura não sustenta.
- Se o SLO fosse mais alto que isso, ele seria violado sem que ninguém pudesse fazer nada.

**Por que 250 ms:**
- O p95 medido nos testes de carga (Atividades 10 e 12) ficou abaixo de 10 ms. 250 ms dá folga para o PostgreSQL frio e para picos.
- Mesmo assim, 250 ms continua abaixo do que um usuário percebe como lento numa listagem.
- 0,25 é um balde do histograma `http_request_duration_seconds`, então o SLI é exato, sem interpolação.

## Orçamento de erro

Com 99,5%, o orçamento é **0,5%** das requisições do mês. A **taxa de queima** mede a velocidade com que ele está sendo gasto:

```
taxa de queima = (1 − SLI na janela) / (1 − 0,995)
```

- **1x** = no ritmo exato de acabar no fim dos 30 dias.
- **14,4x** = acaba em ~2 dias.

O painel **ufla-shop — SLO** mostra o SLI de 30 dias, o orçamento restante e a taxa de queima em 5 min, 1 h e 6 h.

**Política do orçamento:**
- Com mais de **25%** do orçamento sobrando: deploys normais.
- Abaixo de **25%:** só correções e mudanças que reduzem risco, até o orçamento se recuperar.
- **Esgotado:** congela mudanças de funcionalidade. A prioridade passa a ser confiabilidade, e as ações do postmortem entram na frente.

## Alertas

São alertas de múltiplas janelas e múltiplas taxas de queima (Google SRE Workbook, cap. 5). A janela longa garante que não é ruído; a curta faz o alerta parar assim que o problema acaba.

| Alerta | Condição | `for` | Severidade | Significa |
|---|---|---|---|---|
| `UflaShopSLOQueimaRapida` | queima > **14,4x** em 1 h **e** em 5 min | 2 min | critical (pagina) | 2% do orçamento do mês em 1 hora |
| `UflaShopSLOQueimaMedia` | queima > **6x** em 6 h **e** em 30 min | 15 min | critical (pagina) | 5% do orçamento em 6 horas |
| `UflaShopSLOQueimaLenta` | queima > **1x** em 3 d **e** em 6 h | 1 h | warning (tarefa) | o mês não fecha nesse ritmo |
| `UflaShopSLOLatencia` | mais de 30% das requisições acima de 250 ms em 1 h **e** em 5 min | 5 min | warning | queima de 6x no orçamento de latência |
| `UflaShopErros5xxAltos` | mais de 5% de 5xx em 2 min, com ≥ 0,5 req/s | 1 min | warning | sintoma rápido; aparece antes das janelas do SLO |
| `UflaShopApiFora` | nenhum alvo `up` da API | 2 min | critical | sem métricas, o SLO não enxerga nada |

O Alertmanager agrupa por `alertname` e `namespace` e manda tudo o que tem `servico="ufla-shop"` para o receiver **`plantao-loja`** (webhook), inclusive o `RESOLVED`.

Uma regra de inibição cala os avisos (`warning`) da loja enquanto um alerta `critical` do mesmo namespace estiver disparado. Assim, quem está de plantão recebe uma página, não cinco.

Todo alerta tem `runbook_url` apontando para [runbook-erros-5xx.md](runbook-erros-5xx.md).

## Onde está cada coisa

| O quê | Arquivo |
|---|---|
| Métricas RED na API | `app/metricas.py` (`http_requests_total`, `http_request_duration_seconds`) |
| Coleta | `charts/ufla-shop/templates/servicemonitor.yaml` (a cada 15 s) |
| SLIs, taxas de queima e alertas | `charts/ufla-shop/templates/prometheusrule.yaml` (valores em `values.yaml` → `observabilidade.slo`) |
| Painéis | `charts/ufla-shop/dashboards/slo.json` e `golden-signals.json` |
| Roteamento | `plataforma/kube-prometheus-stack.yaml` (`alertmanager.config`) |
| Validação | o CI roda `promtool check rules` sobre as regras renderizadas; `bash plataforma.sh verificar` confere que estão carregadas |

## Ver funcionando

```bash
bash plataforma.sh incidente
```

O comando coloca ~25% do tráfego de production em `/api/erro` por 5 minutos. A saída mostra:
1. o `UflaShopErros5xxAltos` passando por `pending` → `firing`;
2. a taxa de queima de 5 min (~50x);
3. a notificação chegando ao plantão.

No painel de SLO, o orçamento restante cai. Se a carga for mantida por mais tempo (`DURACAO=1500 bash plataforma.sh incidente`, 25 min), a janela de 1 h também passa de 14,4x e o `UflaShopSLOQueimaRapida` pagina.
