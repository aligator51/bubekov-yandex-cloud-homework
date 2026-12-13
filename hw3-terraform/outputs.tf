output "ssh_command" {
  description = "SSH connection command"
  value       = "ssh -i ~/.ssh/${local.vm_name} yc-user@${yandex_compute_instance.bookstore.network_interface[0].nat_ip_address}"
}

output "application_url" {
  description = "Jmix Bookstore URL"
  value       = "http://${yandex_compute_instance.bookstore.network_interface[0].nat_ip_address}:8080"
}
