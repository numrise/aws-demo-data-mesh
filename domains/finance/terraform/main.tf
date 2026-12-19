module "revenue_dp" {
  source = "../../../platform/modules/data-product-bucket"

  domain         = "finance"
  data_product   = "revenue"
  environment    = var.environment
  owner          = "finance-data-team@example.com"
  cost_center    = "CC-3001"
  contract_file  = "${path.module}/../contracts/revenue-v1.yaml"
  partition_keys = { daily_revenue = ["revenue_date"] }

  platform_profile = var.platform_profile
  force_destroy    = var.force_destroy
}

output "revenue" {
  value = module.revenue_dp
}
