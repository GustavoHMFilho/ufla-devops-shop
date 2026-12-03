variable "ambiente" {
  description = "Nome do ambiente; entra no nome de todos os recursos (ufla-shop-<ambiente>-...)."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "ci"], var.ambiente)
    error_message = "ambiente deve ser \"dev\", \"staging\" ou \"ci\"."
  }
}

variable "docker_host" {
  description = "Daemon Docker onde a stack sobe."
  type        = string
  default     = "unix:///var/run/docker.sock"

  validation {
    condition     = can(regex("^(unix|tcp|ssh|npipe)://", var.docker_host))
    error_message = "docker_host precisa comecar com unix://, tcp://, ssh:// ou npipe://."
  }
}

variable "porta_publica" {
  description = "Porta do host onde o nginx atende (http://localhost:<porta>)."
  type        = number
  default     = 8080

  validation {
    condition     = var.porta_publica >= 1024 && var.porta_publica <= 65535 && floor(var.porta_publica) == var.porta_publica
    error_message = "porta_publica deve ser um inteiro entre 1024 e 65535 (portas abaixo de 1024 exigem root)."
  }
}

variable "replicas_api" {
  description = "Quantos containers da API ficam atras do nginx."
  type        = number
  default     = 2

  validation {
    condition     = var.replicas_api >= 1 && var.replicas_api <= 5 && floor(var.replicas_api) == var.replicas_api
    error_message = "replicas_api deve ser um inteiro de 1 a 5."
  }
}

variable "versao_app" {
  description = "Tag da imagem da API construida a partir do Dockerfile e valor de APP_VERSION."
  type        = string
  default     = "tf-local"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._-]{0,63}$", var.versao_app))
    error_message = "versao_app deve ser uma tag Docker valida: minusculas, digitos, '.', '_' ou '-', ate 64 caracteres."
  }
}

variable "versao_postgres" {
  description = "Tag da imagem oficial do PostgreSQL."
  type        = string
  default     = "16-alpine"

  validation {
    condition     = can(regex("^1[4-7](\\.[0-9]+)?(-alpine)?$", var.versao_postgres))
    error_message = "versao_postgres deve ser 14, 15, 16 ou 17 (opcionalmente .minor e -alpine), ex.: 16-alpine."
  }
}

variable "cache_ttl" {
  description = "Segundos que a lista de produtos fica no Redis."
  type        = number
  default     = 30

  validation {
    condition     = var.cache_ttl >= 0 && var.cache_ttl <= 3600
    error_message = "cache_ttl deve ficar entre 0 e 3600 segundos."
  }
}

variable "memoria_api_mb" {
  description = "Limite de memoria de cada container da API, em MB."
  type        = number
  default     = 256

  validation {
    condition     = var.memoria_api_mb >= 128 && var.memoria_api_mb <= 2048
    error_message = "memoria_api_mb deve ficar entre 128 e 2048."
  }
}
