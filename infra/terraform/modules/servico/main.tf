# Modulo "servico": um container ligado a rede da stack, com env, portas,
# volumes, arquivos, limite de memoria e healthcheck. Usado para o banco,
# o cache, cada replica da API e o nginx.
resource "docker_container" "este" {
  name        = var.nome
  image       = var.imagem
  restart     = "unless-stopped"
  memory      = var.memoria_mb
  memory_swap = var.memoria_mb # igual a memory = sem swap (e sem o default 2x do Docker virar drift)
  command     = var.comando
  must_run    = true

  env = [for chave, valor in var.env : "${chave}=${valor}"]

  # com healthcheck, o apply espera o container ficar healthy
  wait         = var.healthcheck != null
  wait_timeout = 120

  networks_advanced {
    name    = var.rede
    aliases = var.aliases
  }

  dynamic "ports" {
    for_each = var.portas
    content {
      internal = ports.value.interna
      external = ports.value.externa
    }
  }

  dynamic "volumes" {
    for_each = var.volumes
    content {
      volume_name    = volumes.value.volume
      container_path = volumes.value.caminho
    }
  }

  dynamic "upload" {
    for_each = var.arquivos
    content {
      file    = upload.key
      content = upload.value
    }
  }

  dynamic "healthcheck" {
    for_each = var.healthcheck == null ? [] : [var.healthcheck]
    content {
      test         = healthcheck.value.teste
      interval     = healthcheck.value.intervalo
      timeout      = healthcheck.value.timeout
      retries      = healthcheck.value.tentativas
      start_period = healthcheck.value.inicio
    }
  }

  dynamic "labels" {
    for_each = var.rotulos
    content {
      label = labels.key
      value = labels.value
    }
  }
}
