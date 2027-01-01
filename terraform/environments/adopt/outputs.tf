# outputs.tf
output "intranet_ip" {
  description = "The address Hyper-V reports for the server this folder took over (null until it reports one)"
  value       = try(local.intranet_ips[0], null)
}
