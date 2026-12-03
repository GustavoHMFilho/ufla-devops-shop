output "nome" {
  description = "Nome do container."
  value       = docker_container.este.name
}

output "id_curto" {
  description = "Primeiros 12 caracteres do id do container."
  value       = substr(docker_container.este.id, 0, 12)
}

output "ip" {
  description = "IP do container na rede da stack."
  value       = docker_container.este.network_data[0].ip_address
}
