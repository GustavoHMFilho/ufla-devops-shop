#!/usr/bin/env bash
# Prova da Atividade 13: a stack inteira sai do codigo Terraform, e destroy
# seguido de apply devolve a aplicacao respondendo. Roda no GitHub Actions
# (ou na maquina do aluno, com Docker e Terraform instalados).
# Uso: bash scripts/atividade-13.sh    (a partir da raiz do repositorio)
set -Eeuo pipefail

RAIZ=$(pwd)
mkdir -p evidencias
exec > >(tee "$RAIZ/evidencias/atividade-13.log") 2>&1
cd infra/terraform

VARS=(-var ambiente=ci -var porta_publica=8080 -var replicas_api=2 -var versao_app=tf-ci)
URL=http://localhost:8080
FILTRO=(--filter label=projeto=ufla-devops-shop --filter label=ambiente=ci)

section() { printf '\n===== %s =====\n' "$1"; }
agora() { date -u +%H:%M:%S; }
recursos_docker() {
  echo "containers:"; docker ps -a "${FILTRO[@]}" --format '  {{.Names}}  {{.ID}}  {{.Status}}' | sort
  echo "redes:";      docker network ls "${FILTRO[@]}" --format '  {{.Name}}'
  echo "volumes:";    docker volume ls "${FILTRO[@]}" --format '  {{.Name}}'
}
esperar_loja() {
  for _ in $(seq 1 30); do
    [[ "$(curl -s -o /dev/null -w '%{http_code}' "$URL/ready")" == "200" ]] && return 0
    sleep 2
  done
  echo "a loja nao respondeu em $URL"; return 1
}
amostra() {
  echo "\$ curl -s $URL/ready"; curl -s "$URL/ready"; echo
  echo "--- 4 requisicoes em /api/info (o nginx alterna entre as replicas):"
  for _ in 1 2 3 4; do curl -s "$URL/api/info"; echo; done
}

section "0. VERSOES"
terraform version
docker version --format 'docker {{.Server.Version}}'

section "1. INIT"
terraform init -input=false -no-color | grep -E "Installing|Installed|Terraform has been successfully" || true

section "2. VALIDATION: valores invalidos sao barrados antes de criar qualquer coisa"
tentar_invalido() {
  echo "\$ terraform plan $*"
  if terraform plan -input=false -no-color "$@" > /tmp/invalido.txt 2>&1; then
    echo "ERRO: o plan deveria ter falhado"; exit 1
  fi
  grep -E "Invalid value for variable|var\.[a-z_]+ is | deve " /tmp/invalido.txt | sed "s/^[[:space:]│]*/    /" | head -n 4 || true
}
tentar_invalido -var replicas_api=9
tentar_invalido -var porta_publica=80
tentar_invalido -var ambiente=producao
tentar_invalido -var versao_app=Versao_Com_Maiuscula
echo "--- nenhum recurso foi criado pelas tentativas acima:"
recursos_docker

section "3. APPLY #1 (do zero)"
inicio=$SECONDS
terraform apply -input=false -no-color -auto-approve "${VARS[@]}" > /tmp/apply1.txt 2>&1 || { cat /tmp/apply1.txt; exit 1; }
grep -E "Creation complete|Apply complete" /tmp/apply1.txt || true
echo "[$(agora)] apply #1 levou $(( SECONDS - inicio ))s"
terraform output -no-color
ids_1=$(terraform output -json containers)
esperar_loja
amostra
echo "--- dado gravado antes do destroy:"
curl -s -X POST "$URL/api/produtos" -H 'Content-Type: application/json' \
  -d '{"nome":"Criado antes do destroy","preco":1.5,"estoque":1}'; echo
recursos_docker

section "4. IDEMPOTENCIA: plan logo depois do apply"
set +e
terraform plan -input=false -no-color -detailed-exitcode "${VARS[@]}" > /tmp/plan-pos-apply.txt 2>&1
codigo=$?
set -e
tail -n 3 /tmp/plan-pos-apply.txt
case $codigo in
  0) echo "exit code 0: o codigo e o mundo real estao iguais (nada a mudar)" ;;
  2) echo "exit code 2: DRIFT apos o apply"; grep -E "^\s+[~+-] |# " /tmp/plan-pos-apply.txt | head -n 30; exit 1 ;;
  *) cat /tmp/plan-pos-apply.txt; exit 1 ;;
esac

section "5. DESTROY"
inicio=$SECONDS
terraform destroy -input=false -no-color -auto-approve "${VARS[@]}" > /tmp/destroy.txt 2>&1 || { cat /tmp/destroy.txt; exit 1; }
grep -E "Destruction complete|Destroy complete" /tmp/destroy.txt || true
echo "[$(agora)] destroy levou $(( SECONDS - inicio ))s"
echo "--- o que sobrou no Docker:"
recursos_docker
echo "--- state vazio:"
echo "recursos no state: $(terraform state list | wc -l)"
echo "\$ curl $URL/ready"
curl -s -m 3 "$URL/ready" && { echo "ERRO: ainda respondeu"; exit 1; } || echo "(sem resposta: a stack nao existe mais)"

section "6. APPLY #2 (reproduzir do zero)"
inicio=$SECONDS
terraform apply -input=false -no-color -auto-approve "${VARS[@]}" > /tmp/apply2.txt 2>&1 || { cat /tmp/apply2.txt; exit 1; }
grep -E "Apply complete" /tmp/apply2.txt || true
echo "[$(agora)] apply #2 levou $(( SECONDS - inicio ))s"
esperar_loja
amostra
ids_2=$(terraform output -json containers)
echo "--- containers novos (ids antes -> depois):"
jq -rn --argjson a "$ids_1" --argjson b "$ids_2" \
  '$a | keys[] as $k | "  \($k): \($a[$k]) -> \($b[$k])"'
echo "--- o volume tambem foi recriado do zero (o produto de antes nao existe mais):"
echo "\$ curl -s '$URL/api/busca?q=destroy'"
curl -s "$URL/api/busca?q=destroy"; echo
recursos_docker

section "7. STATE FINAL"
terraform state list
terraform plan -input=false -no-color -detailed-exitcode "${VARS[@]}" > /dev/null && echo "plan final: sem mudancas"
