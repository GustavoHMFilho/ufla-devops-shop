locals {
  prefixo = "ufla-shop-${var.ambiente}"
  raiz    = abspath("${path.root}/../..")

  rotulos = {
    "projeto"    = "ufla-devops-shop"
    "ambiente"   = var.ambiente
    "gerenciado" = "terraform"
  }

  # hash do codigo que entra na imagem: muda o codigo -> reconstroi a imagem
  arquivos_da_imagem = concat(
    tolist(fileset(local.raiz, "app/**")),
    tolist(fileset(local.raiz, "static/**")),
    ["Dockerfile", "requirements.txt"],
  )
  hash_codigo = sha1(join("", [for f in sort(local.arquivos_da_imagem) : filesha1("${local.raiz}/${f}")]))
}

# ---------------------------------------------------------------- rede e volume
resource "docker_network" "loja" {
  name   = "${local.prefixo}-rede"
  driver = "bridge"

  dynamic "labels" {
    for_each = local.rotulos
    content {
      label = labels.key
      value = labels.value
    }
  }
}

resource "docker_volume" "dados_postgres" {
  name = "${local.prefixo}-pgdata"

  dynamic "labels" {
    for_each = local.rotulos
    content {
      label = labels.key
      value = labels.value
    }
  }
}

# --------------------------------------------------------------------- segredo
# a senha do banco nasce aqui e so existe no state (nunca no codigo)
resource "random_password" "postgres" {
  length  = 24
  special = false
}

# --------------------------------------------------------------------- imagens
resource "docker_image" "api" {
  name         = "ufla-shop:${var.versao_app}"
  keep_locally = false

  build {
    context    = local.raiz
    dockerfile = "Dockerfile"
  }

  triggers = {
    codigo = local.hash_codigo
  }
}

resource "docker_image" "postgres" {
  name         = "postgres:${var.versao_postgres}"
  keep_locally = true
}

resource "docker_image" "redis" {
  name         = "redis:7-alpine"
  keep_locally = true
}

resource "docker_image" "nginx" {
  name         = "nginx:1.27-alpine"
  keep_locally = true
}

# ----------------------------------------------------------------- containers
module "postgres" {
  source = "./modules/servico"

  nome       = "${local.prefixo}-postgres"
  imagem     = docker_image.postgres.image_id
  rede       = docker_network.loja.name
  aliases    = ["banco"]
  rotulos    = merge(local.rotulos, { "papel" = "banco" })
  memoria_mb = 512

  env = {
    POSTGRES_DB       = "loja"
    POSTGRES_USER     = "postgres"
    POSTGRES_PASSWORD = random_password.postgres.result
    PGDATA            = "/var/lib/postgresql/data/pgdata"
  }

  volumes = [{
    volume  = docker_volume.dados_postgres.name
    caminho = "/var/lib/postgresql/data"
  }]

  healthcheck = {
    teste = ["CMD-SHELL", "pg_isready -U postgres -d loja"]
  }
}

module "redis" {
  source = "./modules/servico"

  nome       = "${local.prefixo}-redis"
  imagem     = docker_image.redis.image_id
  rede       = docker_network.loja.name
  aliases    = ["cache"]
  rotulos    = merge(local.rotulos, { "papel" = "cache" })
  memoria_mb = 128
  comando    = ["redis-server", "--appendonly", "no", "--maxmemory", "64mb", "--maxmemory-policy", "allkeys-lru"]

  healthcheck = {
    teste = ["CMD", "redis-cli", "ping"]
  }
}

module "api" {
  source = "./modules/servico"
  count  = var.replicas_api

  nome       = "${local.prefixo}-api-${count.index + 1}"
  imagem     = docker_image.api.image_id
  rede       = docker_network.loja.name
  aliases    = ["api"]
  rotulos    = merge(local.rotulos, { "papel" = "api" })
  memoria_mb = var.memoria_api_mb

  env = {
    APP_VERSION  = var.versao_app
    DATABASE_URL = "postgresql://postgres:${random_password.postgres.result}@banco:5432/loja"
    REDIS_URL    = "redis://cache:6379/0"
    CACHE_TTL    = tostring(var.cache_ttl)
  }

  healthcheck = {
    teste = ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/ready', timeout=2)"]
  }

  depends_on = [module.postgres, module.redis]
}

module "nginx" {
  source = "./modules/servico"

  nome       = "${local.prefixo}-nginx"
  imagem     = docker_image.nginx.image_id
  rede       = docker_network.loja.name
  rotulos    = merge(local.rotulos, { "papel" = "proxy" })
  memoria_mb = 64

  portas = [{
    interna = 80
    externa = var.porta_publica
  }]

  arquivos = {
    "/etc/nginx/conf.d/default.conf" = templatefile("${path.module}/nginx.conf.tftpl", {
      apis = [for api in module.api : api.nome]
    })
  }

  healthcheck = {
    teste = ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1/health"]
  }
}
