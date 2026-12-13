terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# ============================================================
# Secrets Manager - DB credential container
#
# Terraform owns the secret's existence and IAM access policy
# ONLY. It never writes, reads back, or plans against the secret
# VALUE, so it never shows up in state or in a `terraform plan`
# diff.
#
# REVISED DESIGN (see Jenkinsfile write-up): Jenkins itself no
# longer calls GetSecretValue/PutSecretValue for this secret at
# all - not even to check whether a value exists. That check and
# the one-time generation of the value both happen ON the EC2
# host, authenticated as this instance's own IAM role via IMDSv2,
# triggered by an SSH command whose output is never captured back
# to the Jenkins process. The only AWS-side caller of this secret's
# VALUE is the EC2 instance itself (its role, below) and, at
# runtime, the application container via that same role.
# ============================================================

resource "aws_secretsmanager_secret" "db_credentials" {
  name                    = var.db_secret_name
  description             = "DB credentials for users-app. Value is managed by Jenkins (see pipeline docs), not by Terraform."
  recovery_window_in_days = 7

  lifecycle {
    prevent_destroy = true
  }
}

# ============================================================
# IAM role for the EC2 instance - read/write access scoped to
# exactly this one secret, nothing else.
# ============================================================

resource "aws_iam_role" "users_app_ec2" {
  name = "${var.instance_name}-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = {
    Name = "${var.instance_name}-role"
  }
}

resource "aws_iam_role_policy" "users_app_secrets_access" {
  name = "${var.instance_name}-secrets-access"
  role = aws_iam_role.users_app_ec2.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "secretsmanager:GetSecretValue",
        "secretsmanager:PutSecretValue",
        "secretsmanager:DescribeSecret"
      ]
      Resource = aws_secretsmanager_secret.db_credentials.arn
    }]
  })
}

resource "aws_iam_instance_profile" "users_app_ec2" {
  name = "${var.instance_name}-profile"
  role = aws_iam_role.users_app_ec2.name
}

# ============================================================
# Security Group
# ============================================================

resource "aws_security_group" "users_app" {
  name        = "users-app-sg"
  description = "Security group for users application server"

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"

    cidr_blocks = var.ssh_cidr
  }

  ingress {
    description = "Flask Application"
    from_port   = 5000
    to_port     = 5000
    protocol    = "tcp"

    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow all outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"

    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "users-app-sg"
  }
}

# ============================================================
# EC2 Instance(s)
#
# NOTE: `count` was added here to support the instance_count
# parameter (requirement 5). This moves this resource's state
# address from aws_instance.users_app to
# aws_instance.users_app[0]. The Jenkinsfile runs a one-time,
# idempotent `terraform state mv` immediately after `terraform
# init` (before every plan) to migrate the existing state entry
# so this does NOT show up as a destroy+recreate on the next
# build. See the pipeline documentation for details - this is
# a state-only rename, it touches no real AWS resource.
# ============================================================

resource "aws_instance" "users_app" {
  count = var.instance_count

  ami                  = var.ami_id
  instance_type        = var.instance_type
  key_name             = var.key_name
  iam_instance_profile = aws_iam_instance_profile.users_app_ec2.name

  vpc_security_group_ids = [
    aws_security_group.users_app.id
  ]

  # Security hardening (section 13): IMDSv2 only. http_tokens = "required"
  # disables the old IMDSv1 unauthenticated-GET endpoint, which is the
  # classic SSRF-to-credential-theft path against EC2 instance roles.
  # This is a mutable, in-place attribute for an existing instance (AWS
  # ModifyInstanceMetadataOptions) - applying it does NOT replace the
  # instance, but it is still a real config change and will correctly
  # show up as an "update in place" in `terraform plan`, which still
  # requires approval under the mandatory-approval rule.
  #
  # http_put_response_hop_limit = 2, NOT 1: the IMDSv2 token request from
  # inside app.py's boto3 client has to cross one extra network hop -
  # container -> docker0 bridge -> host -> IMDS - versus a process running
  # directly on the host. With hop_limit = 1 that PUT is dropped before it
  # reaches 169.254.169.254, boto3 silently gets no credentials, and the
  # app's Secrets Manager call fails - this is exactly what caused `/ready`
  # to report "database":"unreachable" in the first deploy under this
  # design (the app itself was healthy; it just could not authenticate to
  # fetch its DB password). AWS's own guidance for containerized workloads
  # is hop_limit = 2 for this reason.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  tags = {
    Name = var.instance_count > 1 ? "${var.instance_name}-${count.index + 1}" : var.instance_name
  }
}
