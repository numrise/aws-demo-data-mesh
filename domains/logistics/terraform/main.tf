module "shipments_dp" {
  source = "../../../platform/modules/data-product-bucket"

  domain         = "logistics"
  data_product   = "shipments"
  environment    = var.environment
  owner          = "logistics-data-team@example.com"
  cost_center    = "CC-2077"
  contract_file  = "${path.module}/../contracts/shipments-v1.yaml"
  partition_keys = { shipments = ["ship_date"] }

  platform_profile = var.platform_profile
  force_destroy    = var.force_destroy
}

output "shipments" {
  value = module.shipments_dp
}
