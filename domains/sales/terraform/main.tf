module "orders_dp" {
  source = "../../../platform/modules/data-product-bucket"

  domain         = "sales"
  data_product   = "orders"
  environment    = var.environment
  owner          = "sales-data-team@example.com"
  cost_center    = "CC-1042"
  contract_file  = "${path.module}/../contracts/orders-v1.yaml"
  partition_keys = { orders = ["order_date"] }

  platform_profile = var.platform_profile
  force_destroy    = var.force_destroy
}

output "orders" {
  value = module.orders_dp
}
