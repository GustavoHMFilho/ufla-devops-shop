output "url" {
  description = "Endereco da loja (nginx na frente das replicas da API)."
  value       = "http://localhost:${var.porta_publica}"
}

output "rede" {
  description = "Rede Docker onde os containers conversam pelos aliases banco, cache e api."
  value       = docker_network.loja.name
}

output "volume_postgres" {
  description = "Volume com os dados do PostgreSQL."
  value       = docker_volume.dados_postgres.name
}

output "imagem_api" {
  description = "Imagem da API construida a partir do Dockerfile do repositorio."
  value       = "${docker_image.api.name} (${docker_image.api.image_id})"
}

output "containers" {
  description = "Nome -> id curto de cada container da stack."
  value = merge(
    { (module.postgres.nome) = module.postgres.id_curto },
    { (module.redis.nome) = module.redis.id_curto },
    { for api in module.api : api.nome => api.id_curto },
    { (module.nginx.nome) = module.nginx.id_curto },
  )
}

output "senha_postgres" {
  description = "Senha gerada para o PostgreSQL (terraform output -raw senha_postgres)."
  value       = random_password.postgres.result
  sensitive   = true
}
