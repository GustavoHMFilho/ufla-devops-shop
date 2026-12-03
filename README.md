# ufla-devops-shop — plataforma completa

[![CI](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/ci.yml)
[![Reprodutibilidade](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/reprodutibilidade.yml/badge.svg?branch=main)](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/reprodutibilidade.yml)

Projeto final de **DevOps na Prática** (DCC/UFLA) — Gustavo Henrique Moraes Filho.

Uma loja (API FastAPI + PostgreSQL + front estático) entregue por uma plataforma
completa, que sobe inteira com **um comando** num cluster Kubernetes local:

- **GitOps:** o Argo CD implanta *staging* e *production* a partir deste repositório, com `prune` e `selfHeal`;
- **pipeline:** cada PR passa por testes, lint, validação do chart e das regras, scan de vulnerabilidades e segredos, SBOM e um teste deste README numa máquina limpa;
- **observabilidade:** métricas RED, painéis de golden signals e de **SLO declarado** (99,5%), com alertas por taxa de queima do orçamento entregues a um plantão;
- **segurança:** nenhum segredo no Git, senhas geradas por instalação, containers não-root com sistema de arquivos somente leitura, NetworkPolicy no banco e Pod Security Admission.

---

## Subir numa máquina limpa

**Pré-requisitos:**
- Linux, WSL2 ou macOS;
- **Docker 24+ rodando**, com pelo menos **6 GiB de RAM** disponíveis para ele (8 GB na máquina);
- `git` e `curl`;
- porta **8080** livre em `127.0.0.1`.

Não precisa instalar kind, kubectl nem helm. O script baixa as versões travadas em [`plataforma/versoes.env`](plataforma/versoes.env), confere o SHA-256 de cada binário e guarda tudo em `.ferramentas/`. O seu `~/.kube/config` não é tocado.

<!-- passo-a-passo:inicio -->
```bash
git clone https://github.com/GustavoHMFilho/ufla-devops-shop.git
cd ufla-devops-shop
bash plataforma.sh subir
bash plataforma.sh verificar
```
<!-- passo-a-passo:fim -->

O `subir` leva de 8 a 12 minutos na primeira vez (download de imagens) e termina mostrando endereços e senhas. O `verificar` confere **22 pontos**:
- o cluster e o Argo CD;
- a loja de ponta a ponta, com escrita no banco;
- a coleta de métricas, as regras de SLO e os painéis;
- o roteamento de alertas;
- os controles de segurança.

Ele termina com `22 de 22 verificacoes passaram`.

> Esse bloco é executado **literalmente** pelo workflow [Reprodutibilidade](.github/workflows/reprodutibilidade.yml) num runner limpo do GitHub, em todo PR e toda semana. Se o README quebrar, o CI fica vermelho antes de alguém tentar.

### Depois de subir

| O quê | Endereço | Acesso |
|---|---|---|
| Loja (production) | http://loja.localhost:8080 | — |
| Loja (staging) | http://staging.localhost:8080 | — |
| Grafana | http://grafana.localhost:8080 | `admin` / senha em `bash plataforma.sh urls` |
| Prometheus | http://prometheus.localhost:8080 | — |
| Alertmanager | http://alertmanager.localhost:8080 | — |
| Argo CD | http://argocd.localhost:8080 | `admin` / senha em `bash plataforma.sh urls` |

Os nomes `*.localhost` apontam para `127.0.0.1` nos navegadores, então não é preciso editar `/etc/hosts`. Do WSL, abra os endereços no navegador do Windows.

No Grafana, abra os painéis **ufla-shop — Golden signals** e **ufla-shop — SLO**.

```bash
bash plataforma.sh urls                         # enderecos e senhas de novo
bash plataforma.sh kubectl get pods -A          # kubectl ja apontado para o cluster
bash plataforma.sh incidente                    # simula erros 5xx: o alerta dispara e chega ao plantao
bash plataforma.sh destruir                     # apaga o cluster (--tudo apaga tambem .ferramentas/)
```

O `subir` é idempotente: rodar de novo reaproveita o que já existe. Se a porta 8080 estiver ocupada, use `PORTA_HTTP=9090 bash plataforma.sh subir` (e troque a porta nos endereços).

---

## Arquitetura

```
 127.0.0.1:8080 ──► ingress-nginx ─┬─ loja.localhost ──────────► production: API (HPA 2–4) ─► PostgreSQL (StatefulSet + PVC)
  (kind, 1 nó)                     ├─ staging.localhost ───────► staging:    API (1)       ─► PostgreSQL
                                   ├─ grafana / prometheus / alertmanager.localhost ─► monitoring (kube-prometheus-stack)
                                   └─ argocd.localhost ────────► argocd

 GitHub (este repo) ──► Argo CD ──► charts/ufla-shop + values-<ambiente>.yaml ──► staging e production
 Prometheus ──► ServiceMonitor da API ──► regras de SLO ──► Alertmanager ──► plantao-loja (webhook)
```

| Componente | Versão | Papel |
|---|---|---|
| kind | v0.33.0 (Kubernetes 1.37) | cluster local de um nó |
| ingress-nginx | v1.15.1 | entrada HTTP por nome de host |
| Argo CD | v3.6.4 | GitOps: o cluster segue o Git |
| kube-prometheus-stack | 94.4.1 | Prometheus, Alertmanager, Grafana, kube-state-metrics, node-exporter |
| metrics-server | v0.9.1 | CPU dos pods para o HPA |
| `charts/ufla-shop` | este repo | API, PostgreSQL, Ingress, HPA, NetworkPolicy, ServiceMonitor, regras de SLO e painéis |

---

## Como uma mudança chega à produção

```
PR ──► CI (obrigatório para o merge na main)            merge na main ──► imagem publicada no GHCR
        ├─ lint e testes (Python 3.11 e 3.12)                         (tag src-<hash do código>)
        ├─ chart, regras, manifests, terraform, scripts                      │
        ├─ imagem: Trivy (CRITICAL barra), SBOM, segredos          Argo CD vê a nova revisão
        └─ README seguido literalmente numa máquina limpa          e sincroniza staging e production
```

- **Tag imutável derivada do código.** `bash plataforma.sh versao` calcula `src-<12 hex>` a partir de `app/`, `static/`, `Dockerfile` e `requirements.txt`. Se o código da imagem mudar e `charts/ufla-shop/values.yaml` não for atualizado (`bash plataforma.sh versao --escrever`), o CI recusa o PR. O commit que muda o código já diz qual imagem vai para o cluster, e nenhuma tag é sobrescrita.
- **A `main` é protegida:** só entra por PR, com os checks verdes.
- **Rollback é `git revert`.** Alteração manual no cluster (`kubectl edit`, `scale`) é desfeita pelo `selfHeal` em segundos. A prova está em [docs/checkpoint-02.md](docs/checkpoint-02.md).

Detalhes em **[docs/pipeline.md](docs/pipeline.md)**.

## Observabilidade e SLO

- **SLO de disponibilidade:** **99,5%** das requisições de usuário sem 5xx, em 30 dias.
- **SLO de latência:** **95%** abaixo de 250 ms, em 30 dias.
- Os alertas seguem o modelo de **taxa de queima em múltiplas janelas** (14,4x em 1 h + 5 min, 6x em 6 h + 30 min, 1x em 3 d + 6 h). Há também um alerta de sintoma rápido (5xx acima de 5% por 1 min) e um de API fora do ar.
- Tudo é versionado no chart: ServiceMonitor, PrometheusRule e dois painéis do Grafana.

Detalhes em **[docs/slo.md](docs/slo.md)**, **[docs/runbook-erros-5xx.md](docs/runbook-erros-5xx.md)** e no postmortem **[docs/postmortem-2026-12-03-erros-5xx.md](docs/postmortem-2026-12-03-erros-5xx.md)**.

## Segurança

| Controle | Onde |
|---|---|
| Nenhum segredo no Git; senha do banco e do Grafana geradas por instalação | `plataforma.sh` (`namespaces_e_segredos`) |
| Scan de segredos e de vulnerabilidades (Trivy) no CI; SBOM CycloneDX | `.github/workflows/ci.yml` |
| API como usuário 10001, `readOnlyRootFilesystem`, sem capabilities, seccomp `RuntimeDefault`, sem token da ServiceAccount | `charts/ufla-shop/templates/deployment.yaml` |
| PostgreSQL só aceita conexões da API (NetworkPolicy) | `charts/ufla-shop/templates/networkpolicy.yaml` |
| Pod Security Admission: `baseline` obrigatório, `restricted` avisado | namespaces `staging` e `production` |
| Painéis e APIs expostos só em `127.0.0.1` | `plataforma/kind.yaml` |
| Binários baixados com SHA-256 conferido; versões travadas | `plataforma.sh` (`ferramentas`), `plataforma/versoes.env` |

Detalhes e limitações conhecidas em **[docs/seguranca.md](docs/seguranca.md)**.

---

## Desenvolver a aplicação

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
uvicorn app:api --reload        # http://localhost:8000  (API + front + /docs + /metrics)
pytest --cov=app                # os testes nao precisam de banco nem de cache
```

Rotas e variáveis estão em [docs/aplicacao.md](docs/aplicacao.md). Para uma stack só com Docker (PostgreSQL, Redis, 2 réplicas da API e nginx), há o ambiente Terraform em [`infra/terraform/`](infra/terraform) ([docs/atividade-13.md](docs/atividade-13.md)).

Depois de mudar `app/`, `static/`, `Dockerfile` ou `requirements.txt`, rode `bash plataforma.sh versao --escrever` antes do commit.

## Mapa do repositório

| Caminho | Conteúdo |
|---|---|
| `plataforma.sh`, `plataforma/` | sobe, verifica e destrói a plataforma; versões travadas; valores do kube-prometheus-stack |
| `charts/ufla-shop/` | chart da aplicação (dois ambientes), regras de SLO e painéis |
| `gitops/applications/` | as Applications do Argo CD (staging e production) |
| `app/`, `static/`, `tests/`, `Dockerfile` | a aplicação, os testes e a imagem |
| `.github/workflows/ci.yml`, `reprodutibilidade.yml` | pipeline do projeto final |
| `infra/terraform/` | ambiente de desenvolvimento em Docker com Terraform |
| `docs/` | SLO, pipeline, segurança, runbook, postmortem e o relatório de cada atividade |
| `k8s/`, `observabilidade/`, `gitops/sealed-secrets/`, `scripts/atividade-*.sh`, `.github/workflows/atividade-*.yml`, `checkpoint-*.yml` | histórico das atividades (cada um roda só na própria branch) |

## Problemas comuns

| Sintoma | Causa e solução |
|---|---|
| `o Docker esta instalado mas nao responde` | Inicie o Docker (`sudo service docker start` no WSL) e confira se seu usuário está no grupo `docker`. |
| `address already in use` na porta 8080 | `bash plataforma.sh destruir` e depois `PORTA_HTTP=9090 bash plataforma.sh subir`. |
| Pods `Pending` ou `OOMKilled`; o `subir` passa de 15 min | Falta memória para o Docker. No WSL, crie `%UserProfile%\.wslconfig` com `[wsl2]` e `memory=8GB`, rode `wsl --shutdown` e tente de novo. |
| `nao ficou Synced/Healthy` | O Argo CD lê o **GitHub**, não a sua pasta: mudanças locais só valem depois do push. Veja o detalhe com `bash plataforma.sh kubectl -n argocd get applications`. |
| Navegador não abre `*.localhost` | Use `curl -H 'Host: loja.localhost' http://127.0.0.1:8080/api/info` ou adicione as entradas no `hosts`. |

## Histórico das atividades

| Semana | Entrega | Relatório |
|---|---|---|
| 9 | Kubernetes com kind | [docs/atividade-09.md](docs/atividade-09.md) |
| 10 | Produção de verdade (StatefulSet, Ingress, probes, HPA) | [docs/atividade-10.md](docs/atividade-10.md) |
| Checkpoint 1 | CI/CD, staging e rollback | [docs/checkpoint-01.md](docs/checkpoint-01.md) |
| Checkpoint 2 | GitOps com Argo CD, self-heal e `git revert` | [docs/checkpoint-02.md](docs/checkpoint-02.md) |
| 12 | Métricas RED, painel, alerta e postmortem | [docs/atividade-12.md](docs/atividade-12.md) |
| 13 | Terraform com o provider Docker | [docs/atividade-13.md](docs/atividade-13.md) |
| Final | Esta plataforma | [docs/projeto-final.md](docs/projeto-final.md) |
