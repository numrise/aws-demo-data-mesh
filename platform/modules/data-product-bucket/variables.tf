variable "domain" {
  description = "Owning domain, e.g. sales. Lowercase letters only."
  type        = string
  validation {
    condition     = can(regex("^[a-z]+$", var.domain))
    error_message = "domain must be lowercase letters only."
  }
}

variable "data_product" {
  description = "Data product name, e.g. orders. Lowercase letters and hyphens."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z-]*$", var.data_product))
    error_message = "data_product must be lowercase letters and hyphens."
  }
}

variable "environment" {
  type    = string
  default = "dev"
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}

variable "owner" {
  description = "Email address of the owning team."
  type        = string
  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+$", var.owner))
    error_message = "owner must be an email address."
  }
}

variable "cost_center" {
  type = string
  validation {
    condition     = can(regex("^CC-[0-9]{4}$", var.cost_center))
    error_message = "cost_center must look like CC-1234."
  }
}

variable "contract_file" {
  description = "Path to the data contract. Each model in it becomes a Glue table <domain>_<model> under curated/<model>/."
  type        = string
  default     = null
}

variable "partition_keys" {
  description = "Partition column per contract model, e.g. { orders = [\"order_date\"] }."
  type        = map(list(string))
  default     = {}
}

variable "read_principals" {
  description = "Extra IAM role ARNs allowed to read the curated output port. Most grants should come from consumer subscriptions instead."
  type        = list(string)
  default     = []
}

variable "platform_profile" {
  description = "aws: all features. localstack: LocalStack community (no access points, no Glue). localstack-pro: all features on LocalStack Pro."
  type        = string
  default     = "aws"
  validation {
    condition     = contains(["aws", "localstack", "localstack-pro"], var.platform_profile)
    error_message = "platform_profile must be aws, localstack or localstack-pro."
  }
}

variable "repo_root" {
  description = "Repository root, scanned for consumer subscriptions. Defaults to the repo this module lives in."
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Let terraform destroy delete the bucket with its objects and versions. Keep false; `make destroy` sets it only for teardown."
  type        = bool
  default     = false
}
