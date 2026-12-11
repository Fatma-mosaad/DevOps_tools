output "instance_id" {
  description = "Created EC2 instance ID (first instance - see instance_count note in variables.tf)"

  value = aws_instance.users_app[0].id
}

output "instance_public_ip" {
  description = "Public IP of the EC2 instance (first instance - see instance_count note in variables.tf)"

  value = aws_instance.users_app[0].public_ip
}

output "instance_public_dns" {
  description = "Public DNS of the EC2 instance (first instance - see instance_count note in variables.tf)"

  value = aws_instance.users_app[0].public_dns
}

output "all_instance_public_ips" {
  description = "Public IPs of every EC2 instance created (length = instance_count). Informational only - the pipeline does not yet deploy to anything beyond index 0."

  value = aws_instance.users_app[*].public_ip
}

output "db_secret_arn" {
  description = "ARN of the Secrets Manager secret holding DB credentials. The secret's VALUE is never a Terraform output."

  value = aws_secretsmanager_secret.db_credentials.arn
}
