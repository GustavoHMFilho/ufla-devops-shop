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
- O PR mostra as evidências das execuções (logs do CI e do workflow Reprodutibilidade).
