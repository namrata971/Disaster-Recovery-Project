# Azure SQL Database Configuration
# Geo-replicated database receiving data from AWS RDS

# Azure SQL Server
resource "azurerm_mssql_server" "dr" {
  name                         = "${var.project_name}-sqlserver-${random_string.suffix.result}"
  resource_group_name          = azurerm_resource_group.dr.name
  location                     = azurerm_resource_group.dr.location
  version                      = "12.0"
  administrator_login          = var.sql_admin_username
  administrator_login_password = var.sql_admin_password
  minimum_tls_version          = "1.2"

  azuread_administrator {
    login_username = var.sql_azuread_admin_login
    object_id      = var.sql_azuread_admin_object_id
  }

  public_network_access_enabled = false

  identity {
    type = "SystemAssigned"
  }

  tags = var.tags
}

# Azure SQL Database
resource "azurerm_mssql_database" "dr" {
  name           = var.sql_database_name
  server_id      = azurerm_mssql_server.dr.id
  collation      = "SQL_Latin1_General_CP1_CI_AS"
  license_type   = "LicenseIncluded"
  sku_name       = var.sql_sku_name
  zone_redundant = true
  enclave_type   = "VBS"

  max_size_gb    = var.sql_max_size_gb
  read_scale     = var.sql_read_scale_enabled
  geo_backup_enabled = true

  short_term_retention_policy {
    retention_days           = 35
    backup_interval_in_hours = 24
  }

  long_term_retention_policy {
    weekly_retention  = "P4W"
    monthly_retention = "P12M"
    yearly_retention  = "P5Y"
    week_of_year      = 1
  }

  threat_detection_policy {
    state                      = "Enabled"
    email_account_admins       = "Enabled"
    email_addresses            = [var.dr_team_email]
    retention_days             = 30
    storage_endpoint           = azurerm_storage_account.diagnostics.primary_blob_endpoint
    storage_account_access_key = azurerm_storage_account.diagnostics.primary_access_key
  }

  tags = merge(var.tags, {
    Name        = "${var.project_name}-database"
    Replication = "Target"
    SourceDB    = "AWS-RDS-PostgreSQL"
  })
}

# Transparent Data Encryption
resource "azurerm_mssql_server_transparent_data_encryption" "dr" {
  server_id = azurerm_mssql_server.dr.id
}

# Private Endpoint for SQL Server
resource "azurerm_private_endpoint" "sql" {
  name                = "${var.project_name}-sql-private-endpoint"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  subnet_id           = azurerm_subnet.database.id

  private_service_connection {
    name                           = "${var.project_name}-sql-privateserviceconnection"
    private_connection_resource_id = azurerm_mssql_server.dr.id
    subresource_names              = ["sqlServer"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "sql-dns-zone-group"
    private_dns_zone_ids = [azurerm_private_dns_zone.sql.id]
  }

  tags = var.tags
}

# Private DNS Zone for SQL
resource "azurerm_private_dns_zone" "sql" {
  name                = "privatelink.database.windows.net"
  resource_group_name = azurerm_resource_group.dr.name

  tags = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "sql" {
  name                  = "${var.project_name}-sql-vnet-link"
  resource_group_name   = azurerm_resource_group.dr.name
  private_dns_zone_name = azurerm_private_dns_zone.sql.name
  virtual_network_id    = azurerm_virtual_network.dr.id

  tags = var.tags
}

# SQL Firewall Rule - Allow Azure Services
resource "azurerm_mssql_firewall_rule" "azure_services" {
  name             = "AllowAzureServices"
  server_id        = azurerm_mssql_server.dr.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

# Virtual Network Rule for AKS Subnet
resource "azurerm_mssql_virtual_network_rule" "aks" {
  name      = "${var.project_name}-aks-vnet-rule"
  server_id = azurerm_mssql_server.dr.id
  subnet_id = azurerm_subnet.aks.id
}

# Audit Policy
resource "azurerm_mssql_server_extended_auditing_policy" "dr" {
  server_id                               = azurerm_mssql_server.dr.id
  storage_endpoint                        = azurerm_storage_account.diagnostics.primary_blob_endpoint
  storage_account_access_key              = azurerm_storage_account.diagnostics.primary_access_key
  storage_account_access_key_is_secondary = false
  retention_in_days                       = 90
  log_monitoring_enabled                  = true
}

resource "azurerm_mssql_database_extended_auditing_policy" "dr" {
  database_id                             = azurerm_mssql_database.dr.id
  storage_endpoint                        = azurerm_storage_account.diagnostics.primary_blob_endpoint
  storage_account_access_key              = azurerm_storage_account.diagnostics.primary_access_key
  storage_account_access_key_is_secondary = false
  retention_in_days                       = 90
  log_monitoring_enabled                  = true
}

# Vulnerability Assessment
resource "azurerm_mssql_server_security_alert_policy" "dr" {
  resource_group_name        = azurerm_resource_group.dr.name
  server_name                = azurerm_mssql_server.dr.name
  state                      = "Enabled"
  email_account_admins       = true
  email_addresses            = [var.dr_team_email]
  retention_days             = 30
  storage_endpoint           = azurerm_storage_account.diagnostics.primary_blob_endpoint
  storage_account_access_key = azurerm_storage_account.diagnostics.primary_access_key
}

# Diagnostic Settings for SQL Server
resource "azurerm_monitor_diagnostic_setting" "sql_server" {
  name                       = "${var.project_name}-sql-server-diagnostics"
  target_resource_id         = azurerm_mssql_server.dr.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  enabled_log {
    category = "SQLSecurityAuditEvents"
  }

  enabled_log {
    category = "DevOpsOperationsAudit"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}

# Diagnostic Settings for SQL Database
resource "azurerm_monitor_diagnostic_setting" "sql_database" {
  name                       = "${var.project_name}-sql-database-diagnostics"
  target_resource_id         = azurerm_mssql_database.dr.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  enabled_log {
    category = "SQLInsights"
  }

  enabled_log {
    category = "AutomaticTuning"
  }

  enabled_log {
    category = "QueryStoreRuntimeStatistics"
  }

  enabled_log {
    category = "QueryStoreWaitStatistics"
  }

  enabled_log {
    category = "Errors"
  }

  enabled_log {
    category = "DatabaseWaitStatistics"
  }

  enabled_log {
    category = "Timeouts"
  }

  enabled_log {
    category = "Blocks"
  }

  enabled_log {
    category = "Deadlocks"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}

# Azure Monitor Alerts for SQL Database
resource "azurerm_monitor_metric_alert" "sql_cpu" {
  name                = "${var.project_name}-sql-high-cpu"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_mssql_database.dr.id]
  description         = "Alert when SQL Database CPU exceeds threshold"
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Sql/servers/databases"
    metric_name      = "cpu_percent"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 80
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

resource "azurerm_monitor_metric_alert" "sql_dtu" {
  name                = "${var.project_name}-sql-high-dtu"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_mssql_database.dr.id]
  description         = "Alert when SQL Database DTU exceeds threshold"
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Sql/servers/databases"
    metric_name      = "dtu_consumption_percent"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 80
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

resource "azurerm_monitor_metric_alert" "sql_storage" {
  name                = "${var.project_name}-sql-high-storage"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_mssql_database.dr.id]
  description         = "Alert when SQL Database storage exceeds threshold"
  severity            = 1
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Sql/servers/databases"
    metric_name      = "storage_percent"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 85
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

# Store SQL credentials in Key Vault
resource "azurerm_key_vault_secret" "sql_connection_string" {
  name         = "sql-connection-string"
  value        = "Server=tcp:${azurerm_mssql_server.dr.fully_qualified_domain_name},1433;Initial Catalog=${azurerm_mssql_database.dr.name};Persist Security Info=False;User ID=${var.sql_admin_username};MultipleActiveResultSets=False;Encrypt=True;TrustServerCertificate=False;Connection Timeout=30;"
  key_vault_id = azurerm_key_vault.dr.id

  depends_on = [azurerm_key_vault_access_policy.terraform]

  tags = var.tags
}

resource "azurerm_key_vault_secret" "sql_admin_password" {
  name         = "sql-admin-password"
  value        = var.sql_admin_password
  key_vault_id = azurerm_key_vault.dr.id

  depends_on = [azurerm_key_vault_access_policy.terraform]

  tags = var.tags
}
