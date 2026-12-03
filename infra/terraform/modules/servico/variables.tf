variable "nome" {
  description = "Nome do container."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_.-]{1,62}$", var.nome))
    error_message = "nome deve ter de 2 a 63 caracteres: minusculas, digitos, '_', '.' ou '-'."
  }
}

variable "imagem" {
  description = "Id (ou nome:tag) da imagem."
  type        = string
}

variable "rede" {
  description = "Rede Docker a que o container se conecta."
  type        = string
}

variable "aliases" {
  description = "Nomes DNS do container dentro da rede."
  type        = list(string)
  default     = []
}

variable "env" {
  description = "Variaveis de ambiente (mapa nome -> valor)."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "portas" {
  description = "Portas publicadas no host."
  type = list(object({
    interna = number
    externa = number
  }))
  default = []

  validation {
    condition     = alltrue([for p in var.portas : p.externa >= 1024 && p.externa <= 65535])
    error_message = "portas externas devem ficar entre 1024 e 65535."
  }
}

variable "volumes" {
  description = "Volumes Docker montados no container."
  type = list(object({
    volume  = string
    caminho = string
  }))
  default = []

  validation {
    condition     = alltrue([for v in var.volumes : startswith(v.caminho, "/")])
    error_message = "caminho de cada volume deve ser absoluto (comecar com /)."
  }
}

variable "arquivos" {
  description = "Arquivos gravados no container antes de ele iniciar (caminho -> conteudo)."
  type        = map(string)
  default     = {}
}

variable "comando" {
  description = "Substitui o CMD da imagem (null = usa o da imagem)."
  type        = list(string)
  default     = null
}

variable "healthcheck" {
  description = "Teste de saude; com ele o apply so termina quando o container esta healthy."
  type = object({
    teste      = list(string)
    intervalo  = optional(string, "5s")
    timeout    = optional(string, "3s")
    tentativas = optional(number, 10)
    inicio     = optional(string, "5s")
  })
  default = null
}

variable "memoria_mb" {
  description = "Limite de memoria do container, em MB."
  type        = number
  default     = 256

  validation {
    condition     = var.memoria_mb >= 32
    error_message = "memoria_mb deve ser pelo menos 32."
  }
}

variable "rotulos" {
  description = "Labels Docker do container."
  type        = map(string)
  default     = {}
}
