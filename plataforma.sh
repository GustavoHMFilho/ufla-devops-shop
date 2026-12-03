#!/usr/bin/env bash
#
# plataforma.sh -- sobe, verifica e derruba a plataforma ufla-devops-shop
# num cluster kind local. Unico pre-requisito: Docker rodando (e curl).
#
#   bash plataforma.sh subir        cria o cluster e instala tudo (~10 min na 1a vez)
#   bash plataforma.sh verificar    confere, ponto a ponto, que a plataforma esta de pe
#   bash plataforma.sh urls         enderecos e senhas
#   bash plataforma.sh incidente    simula erros 5xx e mostra o alerta disparando
#   bash plataforma.sh destruir     apaga o cluster (--tudo apaga tambem .ferramentas/)
#   bash plataforma.sh kubectl ...  kubectl ja apontado para o cluster
#   bash plataforma.sh versao       tag da imagem derivada do codigo (--verificar | --escrever)
#
# kind, kubectl e helm sao baixados (versoes travadas em plataforma/versoes.env,
# com checagem de SHA-256) para .ferramentas/ -- nada e instalado no sistema e o
# seu ~/.kube/config nao e tocado.

set -Eeuo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$RAIZ"
# shellcheck source=plataforma/versoes.env
source plataforma/versoes.env

CLUSTER="${CLUSTER:-ufla-devops-shop}"
PORTA_HTTP="${PORTA_HTTP:-8080}"
IMAGEM_REPO="ghcr.io/gustavohmfilho/ufla-devops-shop"
REPO_PADRAO="https://github.com/GustavoHMFilho/ufla-devops-shop.git"

DIR_FERRAMENTAS="$RAIZ/.ferramentas"
BIN="$DIR_FERRAMENTAS/bin"
KIND="$BIN/kind"
KUBECTL="$BIN/kubectl"
HELM="$BIN/helm"
export KUBECONFIG="$DIR_FERRAMENTAS/kubeconfig"
export HELM_CACHE_HOME="$DIR_FERRAMENTAS/helm/cache"
export HELM_CONFIG_HOME="$DIR_FERRAMENTAS/helm/config"
export HELM_DATA_HOME="$DIR_FERRAMENTAS/helm/data"

# ----------------------------------------------------------------- saida
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  VERDE=$'\033[0;32m'; VERMELHO=$'\033[0;31m'; AMARELO=$'\033[0;33m'; NEGRITO=$'\033[1m'; RESET=$'\033[0m'
else
  VERDE=''; VERMELHO=''; AMARELO=''; NEGRITO=''; RESET=''
fi
titulo() { printf '\n%s==> %s%s\n' "$NEGRITO" "$*" "$RESET"; }
ok()     { printf '  %s[ok]%s %s\n' "$VERDE" "$RESET" "$*"; }
aviso()  { printf '  %s[aviso]%s %s\n' "$AMARELO" "$RESET" "$*"; }
falha()  { printf '  %s[erro]%s %s\n' "$VERMELHO" "$RESET" "$*" >&2; exit 1; }
agora()  { date -u +%H:%M:%S; }

k() { "$KUBECTL" "$@"; }

# ------------------------------------------------------------ utilitarios
sha256_de() {  # sha256 de um arquivo, ou da entrada padrao se nao houver argumento
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@" | cut -d' ' -f1
  else shasum -a 256 "$@" | cut -d' ' -f1; fi
}

baixar() {  # baixar <url> <destino>
  if command -v curl >/dev/null 2>&1; then curl -fsSL --retry 3 -o "$2" "$1"
  else wget -q -O "$2" "$1"; fi
}

aleatorio() {  # 32 caracteres hexadecimais aleatorios
  local s
  s="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  printf '%s' "${s:0:32}"
}

http() {  # http <host> <caminho> [opcoes do curl...] -- passa pelo ingress do cluster
  local host="$1" caminho="$2"
  shift 2
  curl -s -m 10 -H "Host: $host" "$@" "http://127.0.0.1:${PORTA_HTTP}${caminho}"
}

prom_valor() {  # primeiro valor de uma consulta instantanea ao Prometheus
  http prometheus.localhost /api/v1/query --get --data-urlencode "query=$1" \
    | sed -n 's/.*"value":\[[^,]*,"\([^"]*\)".*/\1/p'
}

# ------------------------------------------------------------ ferramentas
sistema() {
  case "$(uname -s)" in
    Linux) SO=linux ;;
    Darwin) SO=darwin ;;
    *) falha "sistema $(uname -s) nao suportado (use Linux, WSL2 ou macOS)" ;;
  esac
  case "$(uname -m)" in
    x86_64 | amd64) ARQ=amd64 ;;
    aarch64 | arm64) ARQ=arm64 ;;
    *) falha "arquitetura $(uname -m) nao suportada" ;;
  esac
}

conferir_sha() {  # conferir_sha <arquivo> <sha256 esperado>
  local obtido
  obtido="$(sha256_de "$1")"
  [[ "$obtido" == "$2" ]] || falha "SHA-256 de $(basename "$1") nao confere (esperado $2, obtido $obtido)"
}

ferramentas() {
  sistema
  mkdir -p "$BIN"
  local tmp
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" RETURN

  if [[ ! -x "$KIND" ]] || ! "$KIND" version 2>/dev/null | grep -q " ${KIND_VERSAO} "; then
    printf '  baixando kind %s...\n' "$KIND_VERSAO"
    local url="https://github.com/kubernetes-sigs/kind/releases/download/${KIND_VERSAO}/kind-${SO}-${ARQ}"
    baixar "$url" "$tmp/kind"
    baixar "$url.sha256sum" "$tmp/kind.sha"
    conferir_sha "$tmp/kind" "$(cut -d' ' -f1 "$tmp/kind.sha")"
    install -m 0755 "$tmp/kind" "$KIND"
  fi
  ok "kind    $("$KIND" version | awk '{print $2}')"

  if [[ ! -x "$KUBECTL" ]] || ! "$KUBECTL" version --client 2>/dev/null | grep -q "${KUBECTL_VERSAO}"; then
    printf '  baixando kubectl %s...\n' "$KUBECTL_VERSAO"
    local url="https://dl.k8s.io/release/${KUBECTL_VERSAO}/bin/${SO}/${ARQ}/kubectl"
    baixar "$url" "$tmp/kubectl"
    baixar "$url.sha256" "$tmp/kubectl.sha"
    conferir_sha "$tmp/kubectl" "$(cut -d' ' -f1 "$tmp/kubectl.sha")"
    install -m 0755 "$tmp/kubectl" "$KUBECTL"
  fi
  ok "kubectl ${KUBECTL_VERSAO}"

  if [[ ! -x "$HELM" ]] || ! "$HELM" version --short 2>/dev/null | grep -q "${HELM_VERSAO}"; then
    printf '  baixando helm %s...\n' "$HELM_VERSAO"
    local pacote="helm-${HELM_VERSAO}-${SO}-${ARQ}.tar.gz"
    baixar "https://get.helm.sh/${pacote}" "$tmp/helm.tgz"
    baixar "https://get.helm.sh/${pacote}.sha256sum" "$tmp/helm.sha"
    conferir_sha "$tmp/helm.tgz" "$(cut -d' ' -f1 "$tmp/helm.sha")"
    tar -xzf "$tmp/helm.tgz" -C "$tmp"
    install -m 0755 "$tmp/${SO}-${ARQ}/helm" "$HELM"
  fi
  ok "helm    ${HELM_VERSAO}"
}

pre_requisitos() {
  titulo "Pre-requisitos"
  command -v docker >/dev/null 2>&1 || falha "Docker nao encontrado. Instale: https://docs.docker.com/engine/install/"
  docker info >/dev/null 2>&1 || falha "o Docker esta instalado mas nao responde. Inicie o Docker (no WSL: sudo service docker start) e confira se seu usuario esta no grupo docker."
  ok "docker  $(docker version --format '{{.Server.Version}}' 2>/dev/null)"
  command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || falha "instale curl (sudo apt install -y curl)"
  command -v git >/dev/null 2>&1 || falha "instale git (sudo apt install -y git)"
  local mem_gib
  mem_gib=$(( $(docker info --format '{{.MemTotal}}' 2>/dev/null || echo 0) / 1024 / 1024 / 1024 ))
  if (( mem_gib < 6 )); then
    aviso "o Docker enxerga ${mem_gib} GiB de RAM; a plataforma pede 6 GiB ou mais (no WSL, ajuste memory= no .wslconfig)"
  else
    ok "memoria ${mem_gib} GiB para o Docker"
  fi
  ferramentas
}

# ------------------------------------------------------- versao da imagem
versao_imagem() {  # tag derivada do CONTEUDO do que entra na imagem
  local f
  {
    for f in Dockerfile requirements.txt; do printf '%s  %s\n' "$(sha256_de "$f")" "$f"; done
    find app static -type f ! -path '*/__pycache__/*' ! -name '*.pyc' | LC_ALL=C sort | while read -r f; do
      printf '%s  %s\n' "$(sha256_de "$f")" "$f"
    done
  } | sha256_de | cut -c1-12 | sed 's/^/src-/'
}

tag_nos_values() { awk '/^imagem:/{b=1} b && /^  tag:/{print $2; exit}' charts/ufla-shop/values.yaml; }

cmd_versao() {
  local tag atual
  tag="$(versao_imagem)"
  atual="$(tag_nos_values)"
  case "${1:-}" in
    --verificar)
      if [[ "$tag" == "$atual" ]]; then
        echo "ok: charts/ufla-shop/values.yaml aponta para a imagem do codigo atual ($tag)"
      else
        echo "ERRO: o codigo da imagem mudou ($tag) e charts/ufla-shop/values.yaml ainda diz $atual." >&2
        echo "      Rode 'bash plataforma.sh versao --escrever' e faca commit." >&2
        exit 1
      fi ;;
    --escrever)
      sed -i.bak "/^imagem:/,/^[^ ]/ s/^  tag: .*/  tag: ${tag}/" charts/ufla-shop/values.yaml
      rm -f charts/ufla-shop/values.yaml.bak
      echo "charts/ufla-shop/values.yaml: imagem.tag ${atual} -> ${tag}" ;;
    *) echo "$tag" ;;
  esac
}

# --------------------------------------------------------------- etapas
criar_cluster() {
  titulo "Cluster kind '${CLUSTER}'"
  if "$KIND" get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
    ok "cluster ja existe; reaproveitando"
  else
    sed -e "s|__PORTA_HTTP__|${PORTA_HTTP}|" -e "s|__IMAGEM_NO__|${KIND_NODE_IMAGEM}|" \
      plataforma/kind.yaml > "$DIR_FERRAMENTAS/kind.yaml"
    "$KIND" create cluster --name "$CLUSTER" --config "$DIR_FERRAMENTAS/kind.yaml" --wait 180s
  fi
  "$KIND" export kubeconfig --name "$CLUSTER" >/dev/null 2>&1
  k wait --for=condition=Ready node --all --timeout=180s >/dev/null
  ok "no pronto ($(k get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}'))"
}

carregar_imagem() {
  titulo "Imagem da aplicacao"
  local tag img
  tag="$(versao_imagem)"
  img="${IMAGEM_REPO}:${tag}"
  [[ "$tag" == "$(tag_nos_values)" ]] || aviso "values.yaml aponta para $(tag_nos_values), mas o codigo gera $tag (rode: bash plataforma.sh versao --escrever)"
  if docker image inspect "$img" >/dev/null 2>&1; then
    ok "$img ja esta no Docker local"
  elif docker pull -q "$img" >/dev/null 2>&1; then
    ok "$img baixada do GHCR (o mesmo artefato que o CI testou e escaneou)"
  else
    aviso "$img ainda nao foi publicada; construindo localmente a partir do Dockerfile"
    docker build -q -t "$img" . >/dev/null
    ok "$img construida"
  fi
  "$KIND" load docker-image "$img" --name "$CLUSTER" >/dev/null
  ok "imagem carregada no no do kind"
}

instalar_base() {
  titulo "Ingress NGINX e metrics-server"
  k apply -f "https://raw.githubusercontent.com/kubernetes/ingress-nginx/${INGRESS_NGINX_VERSAO}/deploy/static/provider/kind/deploy.yaml" >/dev/null
  k apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/${METRICS_SERVER_VERSAO}/components.yaml" >/dev/null
  if ! k -n kube-system get deploy metrics-server -o jsonpath='{.spec.template.spec.containers[0].args}' | grep -q kubelet-insecure-tls; then
    # o kubelet do kind usa certificado autoassinado
    k -n kube-system patch deployment metrics-server --type=json \
      -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' >/dev/null
  fi
  k -n ingress-nginx rollout status deployment/ingress-nginx-controller --timeout=300s >/dev/null
  # o webhook de admissao precisa aceitar Ingress antes de o helm criar os do Grafana/Prometheus
  local i
  for i in $(seq 1 30); do
    k apply --dry-run=server -f - >/dev/null 2>&1 <<'SONDA' && break
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata: {name: sonda-webhook, namespace: default}
spec:
  ingressClassName: nginx
  rules: [{host: sonda.localhost, http: {paths: [{path: /, pathType: Prefix, backend: {service: {name: sonda, port: {number: 80}}}}]}}]
SONDA
    [[ $i == 30 ]] && falha "o webhook do ingress-nginx nao ficou pronto"
    sleep 5
  done
  ok "ingress-nginx ${INGRESS_NGINX_VERSAO} (porta ${PORTA_HTTP} do host, so em 127.0.0.1)"
  k -n kube-system rollout status deployment/metrics-server --timeout=300s >/dev/null
  ok "metrics-server ${METRICS_SERVER_VERSAO}"
}

namespaces_e_segredos() {
  titulo "Namespaces e segredos (gerados aqui, nunca versionados)"
  local ns
  for ns in staging production monitoring argocd; do
    k create namespace "$ns" --dry-run=client -o yaml | k apply -f - >/dev/null
  done
  for ns in staging production; do
    # Pod Security Admission: barra pod privilegiado; avisa o que nao seguir o perfil restricted
    k label namespace "$ns" --overwrite pod-security.kubernetes.io/enforce=baseline \
      pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted >/dev/null
    if ! k -n "$ns" get secret ufla-shop-secret >/dev/null 2>&1; then
      k -n "$ns" create secret generic ufla-shop-secret --from-literal=POSTGRES_PASSWORD="$(aleatorio)" >/dev/null
    fi
    ok "$ns: PSA baseline (enforce) / restricted (warn) e ufla-shop-secret com senha aleatoria"
  done
  if ! k -n monitoring get secret grafana-admin >/dev/null 2>&1; then
    k -n monitoring create secret generic grafana-admin \
      --from-literal=admin-user=admin --from-literal=admin-password="$(aleatorio)" >/dev/null
  fi
  ok "monitoring: grafana-admin com senha aleatoria (veja: bash plataforma.sh urls)"
}

instalar_observabilidade() {
  titulo "kube-prometheus-stack ${KUBE_PROMETHEUS_STACK_VERSAO} (Prometheus, Alertmanager, Grafana)"
  "$HELM" repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
  "$HELM" upgrade --install kps prometheus-community/kube-prometheus-stack \
    --version "$KUBE_PROMETHEUS_STACK_VERSAO" -n monitoring \
    -f plataforma/kube-prometheus-stack.yaml --wait --timeout 15m >/dev/null
  ok "kube-prometheus-stack instalado"
  k apply -f plataforma/receptor-alertas.yaml >/dev/null
  k -n monitoring rollout status deployment/receptor-alertas --timeout=180s >/dev/null
  ok "receptor de alertas (plantao via webhook)"
}

instalar_argocd() {
  titulo "Argo CD ${ARGOCD_VERSAO}"
  k apply -n argocd --server-side --force-conflicts \
    -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSAO}/manifests/install.yaml" >/dev/null
  # TLS termina no ingress local; componentes sem uso aqui ficam desligados (menos memoria)
  k -n argocd patch configmap argocd-cmd-params-cm --type merge -p '{"data":{"server.insecure":"true"}}' >/dev/null
  k -n argocd scale deployment argocd-dex-server argocd-notifications-controller \
    argocd-applicationset-controller --replicas=0 >/dev/null
  k -n argocd rollout restart deployment/argocd-server >/dev/null
  k -n argocd rollout status deployment/argocd-repo-server --timeout=300s >/dev/null
  k -n argocd rollout status deployment/argocd-server --timeout=300s >/dev/null
  k -n argocd rollout status statefulset/argocd-application-controller --timeout=300s >/dev/null
  local i
  for i in 1 2 3 4 5 6; do
    k apply -f plataforma/argocd-ingress.yaml >/dev/null 2>&1 && break
    sleep 10  # o webhook de admissao do ingress-nginx pode demorar a aceitar
    [[ $i == 6 ]] && falha "nao consegui criar o Ingress do Argo CD"
  done
  ok "Argo CD pronto"
}

origem_git() {
  REPO_URL="${REPO_URL:-}"
  REVISAO="${REVISAO:-}"
  if [[ -z "$REPO_URL" ]]; then
    REPO_URL="$(git remote get-url origin 2>/dev/null || echo "$REPO_PADRAO")"
    # git@github.com:dono/repo.git -> https://github.com/dono/repo.git
    REPO_URL="$(echo "$REPO_URL" | sed -E 's#^git@([^:]+):#https://\1/#')"
  fi
  if [[ -z "$REVISAO" ]]; then
    REVISAO="$(git symbolic-ref -q --short HEAD 2>/dev/null || git rev-parse HEAD 2>/dev/null || echo main)"
  fi
}

esperar_aplicacao() {  # esperar_aplicacao <nome> -- Synced + Healthy
  local app="$1" estado="" i
  for i in $(seq 1 120); do
    estado="$(k -n argocd get application "$app" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)"
    [[ "$estado" == "Synced/Healthy" ]] && { ok "$app: Synced/Healthy"; return 0; }
    (( i % 6 == 0 )) && printf '  [%s] %s: %s\n' "$(agora)" "$app" "${estado:-aguardando}"
    k -n argocd annotate application "$app" argocd.argoproj.io/refresh=normal --overwrite >/dev/null 2>&1 || true
    sleep 5
  done
  k -n argocd get application "$app" -o jsonpath='{range .status.conditions[*]}{.type}: {.message}{"\n"}{end}' >&2 || true
  falha "$app nao ficou Synced/Healthy em 10 minutos (ultimo estado: $estado)"
}

implantar_aplicacoes() {
  titulo "Aplicacoes no Argo CD (GitOps)"
  origem_git
  printf '  repositorio: %s\n  revisao:     %s\n' "$REPO_URL" "$REVISAO"
  if [[ -n "$(git status --porcelain -- charts gitops 2>/dev/null)" ]]; then
    aviso "ha mudancas locais em charts/ ou gitops/: o Argo CD le o GitHub, nao a sua pasta"
  fi
  local f
  for f in gitops/applications/*.yaml; do
    sed -e "s#^\([[:space:]]*repoURL:\).*#\1 ${REPO_URL}#" \
        -e "s#^\([[:space:]]*targetRevision:\).*#\1 ${REVISAO}#" "$f" | k apply -f - >/dev/null
  done
  esperar_aplicacao ufla-shop-staging
  esperar_aplicacao ufla-shop-production
}

esperar_loja() {
  local host="$1" i
  for i in $(seq 1 60); do
    [[ "$(http "$host" /ready -o /dev/null -w '%{http_code}')" == "200" ]] && return 0
    sleep 3
  done
  return 1
}

# -------------------------------------------------------------- comandos
cmd_subir() {
  local inicio=$SECONDS
  mkdir -p "$DIR_FERRAMENTAS"
  pre_requisitos
  criar_cluster
  carregar_imagem
  instalar_base
  namespaces_e_segredos
  instalar_observabilidade
  instalar_argocd
  implantar_aplicacoes
  titulo "Loja"
  esperar_loja loja.localhost || falha "a loja nao respondeu em http://loja.localhost:${PORTA_HTTP}/ready"
  ok "production: $(http loja.localhost /api/info)"
  esperar_loja staging.localhost || falha "staging nao respondeu"
  ok "staging:    $(http staging.localhost /api/info)"
  printf '\n%sPlataforma no ar em %d s.%s\n' "$NEGRITO" "$(( SECONDS - inicio ))" "$RESET"
  cmd_urls
  printf '\nProximo passo: %sbash plataforma.sh verificar%s\n' "$NEGRITO" "$RESET"
}

cmd_urls() {
  local graf argo
  graf="$(k -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 -d 2>/dev/null || echo '?')"
  argo="$(k -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' 2>/dev/null | base64 -d 2>/dev/null || echo '?')"
  if [[ -n "${CI:-}" ]]; then  # log de CI e publico: nao imprime as senhas (descartaveis, mas ainda assim)
    graf="(oculta no CI)"; argo="(oculta no CI)"
  fi
  cat <<EOF

  Loja (production)   http://loja.localhost:${PORTA_HTTP}
  Loja (staging)      http://staging.localhost:${PORTA_HTTP}
  Grafana             http://grafana.localhost:${PORTA_HTTP}       admin / ${graf}
                        paineis: "ufla-shop - Golden signals" e "ufla-shop - SLO"
  Prometheus          http://prometheus.localhost:${PORTA_HTTP}
  Alertmanager        http://alertmanager.localhost:${PORTA_HTTP}
  Argo CD             http://argocd.localhost:${PORTA_HTTP}        admin / ${argo}

  kubectl:  bash plataforma.sh kubectl get pods -A
  (*.localhost aponta para 127.0.0.1 nos navegadores; o curl usa o cabecalho Host)
EOF
}

cmd_verificar() {
  local total=0 falhas=0
  checar() {  # checar "<descricao>" <comando...>
    local desc="$1"
    shift
    total=$(( total + 1 ))
    if "$@" >/dev/null 2>&1; then ok "$desc"
    else printf '  %s[falhou]%s %s\n' "$VERMELHO" "$RESET" "$desc"; falhas=$(( falhas + 1 )); fi
  }
  igual() { [[ "$1" == "$2" ]]; }
  sli_disponivel() {  # gera trafego de usuario e espera a regra de gravacao ter valor (ate 2 min)
    local i
    for i in $(seq 1 24); do
      http loja.localhost /api/produtos -o /dev/null
      [[ -n "$(prom_valor 'ufla_shop:sli_disponibilidade:ratio_rate5m{namespace="production"}')" ]] && return 0
      sleep 5
    done
    return 1
  }
  contem() { grep -q -- "$2" <<<"$1"; }

  [[ -x "$KUBECTL" ]] || falha "rode antes: bash plataforma.sh subir"
  titulo "Cluster e GitOps"
  checar "no do kind Ready" k wait --for=condition=Ready node --all --timeout=10s
  checar "Argo CD: ufla-shop-production Synced/Healthy" igual \
    "$(k -n argocd get application ufla-shop-production -o jsonpath='{.status.sync.status}/{.status.health.status}')" "Synced/Healthy"
  checar "Argo CD: ufla-shop-staging Synced/Healthy" igual \
    "$(k -n argocd get application ufla-shop-staging -o jsonpath='{.status.sync.status}/{.status.health.status}')" "Synced/Healthy"
  checar "Argo CD com prune e selfHeal" contem \
    "$(k -n argocd get application ufla-shop-production -o jsonpath='{.spec.syncPolicy.automated}')" '"selfHeal":true'

  titulo "Aplicacao de ponta a ponta"
  checar "production /ready = 200 (banco e cache ok)" igual "$(http loja.localhost /ready -o /dev/null -w '%{http_code}')" 200
  checar "production usa PostgreSQL" contem "$(http loja.localhost /api/info)" '"banco":"postgresql"'
  checar "staging /ready = 200" igual "$(http staging.localhost /ready -o /dev/null -w '%{http_code}')" 200
  local marca
  marca="verificacao-$(date +%s)"
  http loja.localhost /api/produtos -X POST -H 'Content-Type: application/json' \
    -d "{\"nome\":\"${marca}\",\"preco\":1.0,\"estoque\":1}" >/dev/null
  checar "escrita e leitura no banco (POST + busca)" contem "$(http loja.localhost "/api/busca?q=${marca}")" "$marca"
  checar "HPA de production ativo (2 a 4 replicas)" contem "$(k -n production get hpa ufla-shop -o jsonpath='{.spec.minReplicas}-{.spec.maxReplicas}')" "2-4"

  titulo "Observabilidade"
  checar "Prometheus raspa a API em production" test "$(prom_valor 'count(up{job="ufla-shop",namespace="production"} == 1)')" -ge 1
  checar "Prometheus raspa a API em staging" test "$(prom_valor 'count(up{job="ufla-shop",namespace="staging"} == 1)')" -ge 1
  local regras
  regras="$(http prometheus.localhost /api/v1/rules)"
  checar "regras de SLO carregadas (queima rapida, media e lenta)" contem "$regras" '"name":"UflaShopSLOQueimaLenta"'
  checar "alerta de erro 5xx carregado" contem "$regras" '"name":"UflaShopErros5xxAltos"'
  checar "SLI de disponibilidade calculado (com trafego de usuario)" sli_disponivel
  local senha
  senha="$(k -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d)"
  checar "Grafana: painel de golden signals" contem "$(http grafana.localhost '/api/search?query=ufla-shop' -u "admin:${senha}")" '"uid":"ufla-golden-signals"'
  checar "Grafana: painel de SLO" contem "$(http grafana.localhost '/api/search?query=ufla-shop' -u "admin:${senha}")" '"uid":"ufla-slo"'
  checar "Alertmanager roteia para o plantao (plantao-loja)" contem "$(http alertmanager.localhost /api/v2/status)" 'plantao-loja'

  titulo "Seguranca"
  checar "API roda como usuario nao-root" igual "$(k -n production get pods -l app=ufla-shop -o jsonpath='{.items[0].spec.securityContext.runAsNonRoot}')" true
  checar "API com sistema de arquivos somente leitura" igual "$(k -n production get pods -l app=ufla-shop -o jsonpath='{.items[0].spec.containers[0].securityContext.readOnlyRootFilesystem}')" true
  checar "NetworkPolicy isola o PostgreSQL" k -n production get networkpolicy postgres
  checar "namespace com Pod Security Admission" igual "$(k get ns production -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')" baseline
  checar "nenhum Secret em texto aberto no Git" bash -c "! git grep -nE '^kind: Secret[[:space:]]*\$' -- charts gitops plataforma"

  printf '\n%s%d de %d verificacoes passaram.%s\n' "$NEGRITO" "$(( total - falhas ))" "$total" "$RESET"
  (( falhas == 0 )) || exit 1
}

cmd_incidente() {
  local duracao="${DURACAO:-300}"
  [[ -x "$KUBECTL" ]] || falha "rode antes: bash plataforma.sh subir"
  titulo "Incidente simulado em production (${duracao}s de trafego, ~25% para /api/erro)"
  k -n production delete pod carga-incidente --ignore-not-found >/dev/null
  k apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: carga-incidente
  namespace: production
  labels: {app: carga-incidente}
spec:
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    seccompProfile: {type: RuntimeDefault}
  containers:
    - name: carga
      image: busybox:1.36.1
      securityContext:
        allowPrivilegeEscalation: false
        capabilities: {drop: [ALL]}
      resources:
        requests: {cpu: 50m, memory: 16Mi}
        limits: {cpu: 500m, memory: 64Mi}
      command: ["sh", "-c"]
      args:
        - |
          fim=\$(( \$(date +%s) + ${duracao} ))
          bate() { while [ \$(date +%s) -lt \$fim ]; do wget -q -O /dev/null "http://ufla-shop\$1" 2>/dev/null; done; }
          bate /api/produtos & bate /api/produtos & bate /api/produtos & bate /api/erro &
          wait
EOF
  k -n production wait --for=condition=Ready pod/carga-incidente --timeout=120s >/dev/null
  printf '  [%s] carga iniciada: 3 clientes em /api/produtos e 1 em /api/erro\n' "$(agora)"
  printf '  acompanhe em http://grafana.localhost:%s  (painel "ufla-shop - Golden signals")\n' "$PORTA_HTTP"

  local estado="" anterior="" i
  for i in $(seq 1 60); do
    estado=inactive
    [[ "$(prom_valor 'ALERTS{alertname="UflaShopErros5xxAltos",namespace="production",alertstate="pending"}')" == "1" ]] && estado=pending
    [[ "$(prom_valor 'ALERTS{alertname="UflaShopErros5xxAltos",namespace="production",alertstate="firing"}')" == "1" ]] && estado=firing
    if [[ "$estado" != "$anterior" ]]; then
      printf '  [%s] UflaShopErros5xxAltos: %s  (erro 5m: %s%%, queima do orcamento 5m: %sx)\n' "$(agora)" "$estado" \
        "$(prom_valor '100 * (1 - ufla_shop:sli_disponibilidade:ratio_rate5m{namespace="production"})' | cut -c1-5)" \
        "$(prom_valor 'ufla_shop:queima_orcamento:rate5m{namespace="production"}' | cut -c1-5)"
      anterior="$estado"
    fi
    [[ "$estado" == "firing" ]] && break
    sleep 10
  done
  [[ "$estado" == "firing" ]] || falha "o alerta nao disparou em 10 minutos"
  sleep 20
  printf '\n  Notificacoes recebidas pelo plantao (webhook):\n'
  k -n monitoring logs deploy/receptor-alertas 2>/dev/null | grep NOTIFICACAO | tail -n 5 | sed 's/^/    /' || true
  printf '\n  Mitigando: removendo a carga com erro...\n'
  k -n production delete pod carga-incidente --wait=false >/dev/null
  ok "incidente encerrado; o alerta volta a 'inactive' em ~2 min (janela de avaliacao)"
  echo "  Runbook: docs/runbook-erros-5xx.md  |  SLO: docs/slo.md"
}

cmd_destruir() {
  titulo "Destruindo o cluster '${CLUSTER}'"
  if [[ -x "$KIND" ]] && "$KIND" get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
    "$KIND" delete cluster --name "$CLUSTER"
  else
    ok "nao ha cluster '${CLUSTER}'"
  fi
  if [[ "${1:-}" == "--tudo" ]]; then
    rm -rf "$DIR_FERRAMENTAS"
    ok ".ferramentas/ removido"
  fi
}

ajuda() { sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//'; }

case "${1:-ajuda}" in
  subir) cmd_subir ;;
  verificar) cmd_verificar ;;
  incidente) cmd_incidente ;;
  urls) cmd_urls ;;
  destruir) shift; cmd_destruir "$@" ;;
  versao) shift; cmd_versao "$@" ;;
  ferramentas) mkdir -p "$DIR_FERRAMENTAS"; ferramentas ;;
  kubectl) shift; k "$@" ;;
  ajuda | -h | --help) ajuda ;;
  *) echo "comando desconhecido: $1"; ajuda; exit 1 ;;
esac
