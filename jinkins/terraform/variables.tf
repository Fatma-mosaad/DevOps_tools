variable "aws_region" {
  type        = string
  description = "AWS region"

  default = "eu-central-1"
}

variable "ami_id" {
  type        = string
  description = "Linux AMI ID"
}

variable "instance_type" {
  type        = string
  description = "EC2 instance type"

  default = "t3.micro"
}

variable "key_name" {
  type        = string
  description = "Existing EC2 key pair name"
}

variable "ssh_cidr" {
  type        = list(string)
  description = "CIDR ranges allowed to access SSH"
}

# ============================================================
# NEW - sourced from Jenkins build parameters, not terraform-cerd
# ============================================================

variable "instance_name" {
  type        = string
  description = "Value used for the EC2 instance's Name tag"

  default = "users-app-server"

  validation {
    condition     = length(var.instance_name) > 0 && length(var.instance_name) <= 100
    error_message = "instance_name must be between 1 and 100 characters."
  }
}

variable "instance_count" {
  type        = number
  description = <<-EOT
    Number of EC2 instances to create.
    NOTE: the Jenkins Deploy Application / Apply Schema Changes / Health
    Check / Rollback stages are only wired up to target instance index 0
    (aws_instance.users_app[0]). Raising this beyond 1 provisions extra
    instances via Terraform but does NOT currently fan out the
    application deployment or health checks to them - that is a
    separate, not-yet-implemented piece of work. Flagged explicitly
    here and in the pipeline docs rather than left as a silent gap.
  EOT

  default = 1

  validation {
    condition     = var.instance_count >= 1 && var.instance_count <= 3
    error_message = "instance_count must be between 1 and 3."
  }
}

variable "db_secret_name" {
  type        = string
  description = "Name of the AWS Secrets Manager secret that holds the DB credentials (container only - Terraform never manages the secret's value)"

  default = "users-app/db-credentials"
}
