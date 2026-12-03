# Projeto final — plataforma completa, documentada e reprodutível

Gustavo Henrique Moraes Filho — DevOps na Prática (DCC/UFLA)

Este relatório liga cada critério de avaliação ao que foi construído e à evidência de que funciona.

## Como avaliar (máquina limpa)

```bash
git clone https://github.com/GustavoHMFilho/ufla-devops-shop.git
cd ufla-devops-shop
bash plataforma.sh subir
bash plataforma.sh verificar      # 22 de 22 verificacoes passaram
bash plataforma.sh incidente      # opcional: o alerta dispara e chega ao plantao
bash plataforma.sh destruir
```

O único pré-requisito é o Docker rodando, com cerca de 6 GiB de RAM. O script baixa kind, kubectl e helm nas versões travadas e confere o SHA-256 de cada um.

## Critérios

### 1. Funcionamento de ponta a ponta sem passo manual

- `subir` cria o cluster e instala o ingress, o metrics-server, o kube-prometheus-stack e o Argo CD. Também gera os segredos e registra as Applications. A partir daí, o **Argo CD** implanta staging e production a partir do Git.
- Nada é editado à mão: não há `/etc/hosts` nem senha para digitar, e nenhum `kubectl apply` fica a cargo de quem avalia.
- `verificar` prova o resultado em 22 checagens:
  - Argo CD Synced/Healthy com selfHeal;
  - `/ready` nos dois ambientes;
  - **escrita e leitura no PostgreSQL**;
  - HPA;
  - coleta de métricas, regras de SLO e painéis;
  - roteamento do Alertmanager;
  - controles de segurança.

### 2. Qualidade do pipeline

Detalhes em [pipeline.md](pipeline.md).
- Testes em Python 3.11 e 3.12. São os checks obrigatórios da `main` protegida.
- Validação de infraestrutura:
  - `helm lint`/`template`;
  - kubeconform;
  - `promtool check rules`;
  - shellcheck e hadolint;
  - terraform fmt e validate.
- Segurança: Trivy secret scan e Trivy na imagem (CRITICAL corrigível reprova), além do SBOM.
- Imagem com **tag derivada do conteúdo**, publicada no GHCR só na `main` e nunca sobrescrita.
- O workflow **Reprodutibilidade** executa o bloco do README literalmente num runner limpo, em todo PR e toda semana.

### 3. Observabilidade útil com SLO declarado

Detalhes em [slo.md](slo.md).
- SLOs: disponibilidade de **99,5%** e latência de **95% < 250 ms**, em 30 dias.
- Alertas por **taxa de queima em múltiplas janelas** (14,4x / 6x / 1x), mais um alerta de sintoma (5xx) e um de API fora.
- O Alertmanager roteia para um receptor de plantão via webhook, com inibição.
- Painéis "Golden signals" e "SLO" versionados no chart.
- Runbook e postmortem da Atividade 12.

### 4. Segurança

Detalhes em [seguranca.md](seguranca.md).
- Nenhum segredo no Git: as senhas são geradas por instalação.
- API não-root, com sistema de arquivos somente leitura, sem capabilities, com seccomp e sem token.
- NetworkPolicy no banco e Pod Security Admission nos namespaces.
- Portas só em `127.0.0.1`.
- Binários com SHA-256 conferido.

### 5. Documentação e reprodutibilidade

- O [README](../README.md) é a porta de entrada: pré-requisitos, passo a passo, URLs, arquitetura, problemas comuns.
- O passo a passo é **testado automaticamente**.
- Evidências reais abaixo.

## Evidências

### README seguido literalmente numa máquina limpa

Execução: [Reprodutibilidade, run 47130145858](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47130145858/job/144337301173), revisão `1f8f20c`, runner `ubuntu-latest` sem nada instalado além do Docker.

O workflow extraiu do README os 4 comandos do bloco "passo a passo":

```
     1	git clone https://github.com/GustavoHMFilho/ufla-devops-shop.git
     2	cd ufla-devops-shop
     3	bash plataforma.sh subir
     4	bash plataforma.sh verificar
```

Saída do `subir` (trecho):

```
==> Pre-requisitos
  [ok] docker  29.4.2
  baixando kind v0.33.0...        [ok] kind    v0.33.0
  baixando kubectl v1.37.3...     [ok] kubectl v1.37.3
  baixando helm v3.22.1...        [ok] helm    v3.22.1
==> Imagem da aplicacao
  [aviso] ghcr.io/gustavohmfilho/ufla-devops-shop:src-202fc4755431 ainda nao foi publicada; construindo localmente a partir do Dockerfile
==> Aplicacoes no Argo CD (GitOps)
  [ok] ufla-shop-staging: Synced/Healthy
  [ok] ufla-shop-production: Synced/Healthy
==> Loja
  [ok] production: {"aplicacao":"ufla-devops-shop","versao":"src-202fc4755431","banco":"postgresql",...}
  [ok] staging:    {"aplicacao":"ufla-devops-shop","versao":"src-202fc4755431","banco":"postgresql",...}
Plataforma no ar em 218 s.
  Grafana             http://grafana.localhost:8080       admin / (oculta no CI)
```

Saída do `verificar`:

```
==> Cluster e GitOps
  [ok] no do kind Ready
  [ok] Argo CD: ufla-shop-production Synced/Healthy
  [ok] Argo CD: ufla-shop-staging Synced/Healthy
  [ok] Argo CD com prune e selfHeal
==> Aplicacao de ponta a ponta
  [ok] production /ready = 200 (banco e cache ok)
  [ok] production usa PostgreSQL
  [ok] staging /ready = 200
  [ok] escrita e leitura no banco (POST + busca)
  [ok] HPA de production ativo (2 a 4 replicas)
==> Observabilidade
  [ok] Prometheus raspa a API em production
  [ok] Prometheus raspa a API em staging
  [ok] regras de SLO carregadas (queima rapida, media e lenta)
  [ok] alerta de erro 5xx carregado
  [ok] SLI de disponibilidade calculado (com trafego de usuario)
  [ok] Grafana: painel de golden signals
  [ok] Grafana: painel de SLO
  [ok] Alertmanager roteia para o plantao (plantao-loja)
==> Seguranca
  [ok] API roda como usuario nao-root
  [ok] API com sistema de arquivos somente leitura
  [ok] NetworkPolicy isola o PostgreSQL
  [ok] namespace com Pod Security Admission
  [ok] nenhum Secret em texto aberto no Git

22 de 22 verificacoes passaram.
```

### Incidente simulado: o alerta dispara e chega ao plantão

```
==> Incidente simulado em production (300s de trafego, ~25% para /api/erro)
  [14:48:42] carga iniciada: 3 clientes em /api/produtos e 1 em /api/erro
  [14:48:42] UflaShopErros5xxAltos: inactive  (erro 5m: 0%, queima do orcamento 5m: 0x)
  [14:49:22] UflaShopErros5xxAltos: pending  (erro 5m: 29.77%, queima do orcamento 5m: 59.54x)
  [14:50:22] UflaShopErros5xxAltos: firing  (erro 5m: 26.31%, queima do orcamento 5m: 52.63x)

  Notificacoes recebidas pelo plantao (webhook):
    [14:50:24] NOTIFICACAO FIRING   UflaShopErros5xxAltos ns=production severity=warning inicio=2026-12-03T14:50:14.278Z | ufla-shop: 26.32% das respostas com erro 5xx em production
```

Do início do erro até a notificação foram **1 min 42 s**. A queima de ~53x mostra o impacto no SLO: nesse ritmo, o orçamento de 30 dias acabaria em ~14 horas.

### Pipeline

[CI, run 47130145855](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47130145855): todos os jobs verdes.
- Testes em Python 3.11 e 3.12.
- `versao --verificar`, shellcheck e hadolint.
- `helm lint`/`template`, kubeconform e `promtool check rules`.
- Painéis do Grafana e `terraform validate`.
- Trivy (segredos e imagem) e SBOM.

### O que a primeira execução pegou

A primeira execução do workflow Reprodutibilidade ([run 47128505066](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47128505066)) terminou com **21 de 22**:
- **O que falhou:** a checagem do SLI rodou logo depois do `subir`. Nesse momento ainda não havia tráfego de usuário na janela, e a regra de gravação não tinha série.
- **Correção (`1f8f20c`):** o `verificar` passou a gerar tráfego e esperar até 2 min pela série.
- **Ajuste extra:** as senhas descartáveis deixaram de aparecer no log público do CI.

Esse é exatamente o tipo de falha que só aparece numa máquina limpa, e por isso o teste existe.
