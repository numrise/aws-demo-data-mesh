terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  backend "s3" {
    key = "platform/catalog/terraform.tfstate"
  }
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "aws_endpoint" {
  type    = string
  default = null
}

provider "aws" {
  region                      = var.aws_region
  s3_use_path_style           = var.aws_endpoint != null
  skip_credentials_validation = var.aws_endpoint != null
  skip_requesting_account_id  = var.aws_endpoint != null
  skip_metadata_api_check     = var.aws_endpoint != null

  endpoints {
    s3     = var.aws_endpoint
    glue   = var.aws_endpoint
    athena = var.aws_endpoint
    sts    = var.aws_endpoint
  }

  default_tags {
    tags = {
      "data-mesh:managed-by" = "terraform"
      "data-mesh:owner"      = "platform-team@example.com"
    }
  }
}
