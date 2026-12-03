# Postmortem — Respostas 5xx na API da loja (incidente simulado)

| | |
|---|---|
| **Data** | 2026-12-03 (horários em UTC; Brasília = UTC−3) |
| **Duração do impacto** | 2 min 34 s (05:08:47 → 05:11:21) |
| **Severidade** | SEV-2: degradação parcial, cerca de 1 em cada 3 requisições falhando |
| **Serviço** | ufla-shop (namespace `production`) |
| **Detecção** | alerta `UflaShopErros5xxAltos`, 1 min 41 s após o início |
| **Autor** | Gustavo Henrique Moraes Filho |
| **Status** | encerrado; ações em andamento |

> **Formato sem culpados.** Este documento olha para o **sistema** (código, configuração, processo e ferramentas), não para pessoas. A pergunta não é "quem errou", e sim "o que permitiu que isso acontecesse e o que muda para não acontecer de novo".

> **Sobre a simulação.** O incidente foi provocado de propósito, no exercício da Atividade 12, num cluster kind no GitHub Actions ([run 47039655400](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47039655400)). O gatilho foi passar a enviar ~20 req/s para `GET /api/erro`, rota que a aplicação traz para simular falhas, enquanto o tráfego normal (~40 req/s em `/api/produtos`) continuava. Todos os números e horários abaixo são **medidos** pelo Prometheus e pelo roteiro, não estimados.

## Resumo

Durante 2 min 34 s, a API da loja respondeu **HTTP 500 a 33% das requisições** no pico. As falhas ficaram concentradas na rota `/api/erro`. O restante da loja (catálogo, busca, carrinho) seguiu respondendo normalmente, com p95 de ~5 ms.

O alerta de taxa de erro disparou **1 min 41 s** depois do início e chegou ao plantão pelo Alertmanager com o link do runbook. A mitigação foi interromper o tráfego para a rota com defeito, e a taxa de erro voltou a zero.

## Impacto

| Medida | Valor | Fonte |
|---|---|---|
| Requisições de usuário na janela do incidente | 14.867 | `increase(http_requests_total{route!~"/health\|/ready"})` |
| Respostas 5xx | **3.091** (20,8% da janela) | idem, `status=~"5.."` |
| Rotas com 5xx | só `/api/erro` (3.091) | `sum by (route)` |
| Pico da taxa de erro (janela de 2 min) | **33,6%** | `max_over_time(ufla_shop:http_errors_5xx:ratio2m)` |
| Latência p95 no pico | ~5 ms (sem degradação) | `ufla_shop:http_latency_p95:2m` |
| Saturação | CPU < 10% do limit, 2 réplicas, sem reinício | painel "Saturação" |
| Dados | nenhuma perda; pedidos e carrinhos intactos | o PostgreSQL não foi afetado |

Os quatro golden signals contam a história: **tráfego** subiu (de ~40 para ~60 req/s), **erros** saltaram para 33%, **latência** e **saturação** ficaram estáveis. O problema não era capacidade; era uma rota que falha.

![Painel durante o incidente](img/atividade-12/painel-durante-incidente.png)

## Linha do tempo

| UTC | Brasília | Evento |
|---|---|---|
| 05:06:47 | 02:06:47 | Tráfego normal: ~35–40 req/s em `/api/produtos`, taxa de erro 0% |
| **05:08:47** | **02:08:47** | **Início:** ~20 req/s passam a chegar em `GET /api/erro`, que responde 500 |
| 05:09:17 | 02:09:17 | Taxa de erro (2 min) em 3% |
| 05:09:28 | 02:09:28 | Alerta passa a **pending**: taxa em 11,9%, acima do limiar de 5% |
| **05:10:28** | **02:10:28** | Alerta **firing**, depois de 1 min em pending (`for: 1m`): taxa em 28,2% |
| 05:10:34 | 02:10:34 | **Plantão notificado** (webhook `plantao-loja`): *"ufla-shop: 28.2% das respostas com erro 5xx em production"*, com o link do runbook |
| 05:10:34–05:11:20 | | Diagnóstico pelo painel: "Erros 5xx por rota" mostra só `/api/erro`; latência e saturação normais; o restante da loja segue em 200 |
| **05:11:21** | **02:11:21** | **Mitigação:** o tráfego para a rota com defeito é interrompido. Fim do impacto |
| 05:11:17–05:12:47 | | A taxa de 2 min cai: 33% → 31% → 23% → 13% (a janela ainda contém os erros antigos) |
| 05:13:09 | 02:13:09 | Alerta **resolvido** no Prometheus |
| 05:13:34 | 02:13:34 | Plantão recebe o **RESOLVED** |

| Métrica | Valor |
|---|---|
| Tempo até detectar (início → firing) | **1 min 41 s** |
| Tempo até notificar (início → plantão) | **1 min 47 s** |
| Tempo até mitigar depois do alerta (firing → mitigação) | **53 s** |
| Duração do impacto (início → mitigação) | **2 min 34 s** |
| Atraso do alerta para "voltar" (mitigação → resolved) | 1 min 48 s |

## Causa

**Gatilho:** requisições chegando a `GET /api/erro`, que por definição sempre responde 500.

**Por que um cliente conseguiu provocar 500 em produção? (5 porquês)**
1. Porque `/api/erro` responde 500 sempre. Ela existe para simular falhas.
2. Porque essa rota de diagnóstico está **ativa em produção**: não há feature flag nem variável que a desligue fora de staging.
3. Porque o Ingress de produção encaminha **todo** o prefixo `/api` para a API. Nada filtra rotas internas ou de diagnóstico.
4. Porque o chart não separa rotas públicas de rotas de operação. `/metrics` também está acessível pelo Ingress.
5. Porque não existe verificação, nem no CI nem na revisão do chart, que confira o que fica exposto publicamente.

**Fatores que contribuíram:**
- **Sem limite de taxa** por cliente no ingress-nginx: um único cliente gerou 20 req/s de erro.
- **Janela do alerta:** `rate[2m]` com `for: 1m` deu ~1 min 40 s de detecção, e o alerta só voltou ao normal 1 min 48 s **depois** da mitigação. É um trade-off consciente (evita alerta por pico de 10 s), mas não estava documentado.
- **Sem SLO definido:** o limiar de 5% foi escolhido por bom senso, não a partir de um orçamento de erro.

## O que funcionou

- **O alerta disparou e chegou a alguém** em menos de 2 minutos: Prometheus → Alertmanager → rota `servico="ufla-shop"` → webhook do plantão. O RESOLVED também chegou.
- **O painel respondeu "onde" em um olhar.** O painel "Erros 5xx por rota" mostrou uma única rota, e latência e saturação estáveis descartaram problema de capacidade ou de banco. Ninguém precisou abrir log.
- **Rota como molde nas métricas** (`route="/api/produtos/{produto_id}"`): a quebra por rota existe sem explodir a cardinalidade.
- **As probes não poluíram a conta:** `/health` e `/ready` ficam fora do numerador e do denominador.
- **O resto da loja não foi afetado:** nenhum pod reiniciou, o HPA não precisou escalar, nenhum dado foi perdido.

## O que não funcionou

- Uma rota que existe só para testes estava acessível publicamente em produção.
- O alerta continuou disparado por quase 2 minutos depois que o problema acabou. Num plantão real, isso gera dúvida ("ainda está acontecendo?").
- O painel mostra a taxa de erro, mas não o quanto do **orçamento de erro** foi consumido.

## Onde tivemos sorte

- A falha caiu numa rota que nenhum fluxo de compra usa. Se fosse em `/api/carrinho/{id}/finalizar`, seriam pedidos perdidos.
- O incidente aconteceu com tráfego baixo e estável, o que deixou o sinal limpo no painel.

## Ações

| # | Ação | Tipo | Responsável | Prazo | Como saber que terminou |
|---|---|---|---|---|---|
| 1 | Desligar `/api/erro` fora de staging, com variável `ROTAS_DIAGNOSTICO=false` em `values-production.yaml` | Prevenção | Gustavo (dev da loja) | **2026-12-10** | `curl loja.local/api/erro` em production → 404; teste automatizado cobrindo a flag |
| 2 | Tirar `/metrics` e as rotas de operação do Ingress público (o Prometheus raspa pelo Service interno) | Prevenção | Gustavo (dev da loja) | **2026-12-10** | `curl loja.local/metrics` → 404; target no Prometheus continua `up` |
| 3 | Teste no CI que renderiza o chart de production e falha se uma rota de diagnóstico estiver exposta | Prevenção | Gustavo (dev da loja) | **2026-12-17** | PR com o teste; o pipeline fica vermelho ao reintroduzir a rota |
| 4 | Limite de taxa por IP no ingress-nginx (`limit-rps`) para a API | Mitigação | Gustavo (plantão/infra) | **2026-12-17** | Teste de carga de um único IP recebe 503 do ingress, não da API |
| 5 | Definir SLO de disponibilidade (99,5% em 30 dias) e trocar o alerta fixo de 5% por alerta de **burn rate** em duas janelas (5 min e 1 h) | Detecção | Gustavo (plantão/infra) | **2026-12-17** | PrometheusRule nova no chart; painel com orçamento de erro restante |
| 6 | Documentar no runbook o atraso esperado do alerta (janela de 2 min) e a consulta de 1 min para confirmar a mitigação | Resposta | Gustavo (plantão/infra) | **2026-12-05** | Seção nova em `docs/runbook-erros-5xx.md` |
| 7 | Repetir este cenário como *game day* mensal e registrar tempo de detecção e de mitigação | Preparação | Gustavo (plantão/infra) | **2027-01-14** | Segundo postmortem com os números comparados a este |

Cada ação vira uma issue no repositório e é revisada na reunião semanal até ser fechada.

## Lições

1. **Medir por rota e por status, com o molde da rota, transforma "a API está com erro" em "esta rota está com erro" em segundos.**
2. **Detecção rápida não basta se o alerta demora a "desligar".** A janela de avaliação faz parte do desenho do alerta e precisa estar no runbook.
3. **Ferramenta de teste em produção é superfície de incidente.** O que existe para simular falha tem que ser desligado por configuração, não por convenção.
