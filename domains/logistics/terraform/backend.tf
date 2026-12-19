# Plumbing: state backend and provider. The interesting part is main.tf.
terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.37"
    }
  }
  # Partial configuration: bucket and endpoint come from
  # platform/bootstrap/backend.<target>.hcl (see Makefile).
  backend "s3" {
    key = "domains/logistics/terraform.tfstate"
  }
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "platform_profile" {
  description = "aws, localstack or localstack-pro"
  type        = string
  default     = "aws"
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "aws_endpoint" {
  description = "http://localhost:4566 for LocalStack, null for AWS"
  type        = string
  default     = null
}

variable "aws_account_id" {
  description = "Real AWS only: the only account this stack may change (the Makefile sets it from AWS_ACCOUNT_ID)."
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Teardown only: let terraform destroy empty the data product buckets."
  type        = bool
  default     = false
}

provider "aws" {
  region                      = var.aws_region
  allowed_account_ids         = var.aws_account_id == null ? null : [var.aws_account_id]
  s3_use_path_style           = var.aws_endpoint != null
  skip_credentials_validation = var.aws_endpoint != null
  skip_requesting_account_id  = var.aws_endpoint != null
  skip_metadata_api_check     = var.aws_endpoint != null

  endpoints {
    s3        = var.aws_endpoint
    s3control = var.aws_endpoint
    glue      = var.aws_endpoint
    iam       = var.aws_endpoint
    sts       = var.aws_endpoint
    kms       = var.aws_endpoint
  }
}
