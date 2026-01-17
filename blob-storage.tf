# Azure Blob Storage Configuration
# DR storage receiving replication from AWS S3

# Storage Account for application data
resource "azurerm_storage_account" "data" {
  name                     = "${var.project_name}data${random_string.suffix.result}"
  resource_group_name      = azurerm_resource_group.dr.name
  location                 = azurerm_resource_group.dr.location
  account_tier             = "Standard"
  account_replication_type = "GZRS"  # Geo-zone-redundant storage
  account_kind             = "StorageV2"
  access_tier              = "Hot"
  min_tls_version          = "TLS1_2"

  enable_https_traffic_only       = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = true

  blob_properties {
    versioning_enabled       = true
    change_feed_enabled      = true
    change_feed_retention_in_days = 30
    last_access_time_enabled = true

    delete_retention_policy {
      days = 30
    }

    container_delete_retention_policy {
      days = 30
    }
  }

  network_rules {
    default_action             = "Deny"
    bypass                     = ["AzureServices"]
    virtual_network_subnet_ids = [azurerm_subnet.aks.id]
  }

  tags = merge(var.tags, {
    Name        = "${var.project_name}-data-storage"
    Replication = "Target"
    SourceStorage = "AWS-S3"
  })
}

# Blob Container for application data
resource "azurerm_storage_container" "app_data" {
  name                  = "application-data"
  storage_account_name  = azurerm_storage_account.data.name
  container_access_type = "private"
}

# Blob Container for backups
resource "azurerm_storage_container" "backups" {
  name                  = "backups"
  storage_account_name  = azurerm_storage_account.data.name
  container_access_type = "private"
}

# Management Policy for lifecycle management
resource "azurerm_storage_management_policy" "data" {
  storage_account_id = azurerm_storage_account.data.id

  rule {
    name    = "transition-to-cool"
    enabled = true

    filters {
      prefix_match = ["application-data/"]
      blob_types   = ["blockBlob"]
    }

    actions {
      base_blob {
        tier_to_cool_after_days_since_modification_greater_than = 30
        tier_to_archive_after_days_since_modification_greater_than = 90
        delete_after_days_since_modification_greater_than = 365
      }

      snapshot {
        delete_after_days_since_creation_greater_than = 90
      }

      version {
        delete_after_days_since_creation = 90
      }
    }
  }

  rule {
    name    = "backup-retention"
    enabled = true

    filters {
      prefix_match = ["backups/"]
      blob_types   = ["blockBlob"]
    }

    actions {
      base_blob {
        tier_to_archive_after_days_since_modification_greater_than = 7
        delete_after_days_since_modification_greater_than = 2555  # 7 years
      }
    }
  }
}

# Private Endpoint for Blob Storage
resource "azurerm_private_endpoint" "blob" {
  name                = "${var.project_name}-blob-private-endpoint"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  subnet_id           = azurerm_subnet.aks.id

  private_service_connection {
    name                           = "${var.project_name}-blob-privateserviceconnection"
    private_connection_resource_id = azurerm_storage_account.data.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "blob-dns-zone-group"
    private_dns_zone_ids = [azurerm_private_dns_zone.blob.id]
  }

  tags = var.tags
}

# Private DNS Zone for Blob Storage
resource "azurerm_private_dns_zone" "blob" {
  name                = "privatelink.blob.core.windows.net"
  resource_group_name = azurerm_resource_group.dr.name

  tags = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "blob" {
  name                  = "${var.project_name}-blob-vnet-link"
  resource_group_name   = azurerm_resource_group.dr.name
  private_dns_zone_name = azurerm_private_dns_zone.blob.name
  virtual_network_id    = azurerm_virtual_network.dr.id

  tags = var.tags
}

# Role Assignment for AKS to access Blob Storage
resource "azurerm_role_assignment" "aks_storage_blob_data_contributor" {
  scope                = azurerm_storage_account.data.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_kubernetes_cluster.dr.kubelet_identity[0].object_id
}

# Diagnostic Settings for Storage Account
resource "azurerm_monitor_diagnostic_setting" "storage_account" {
  name                       = "${var.project_name}-storage-diagnostics"
  target_resource_id         = azurerm_storage_account.data.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  metric {
    category = "Transaction"
    enabled  = true
  }

  metric {
    category = "Capacity"
    enabled  = true
  }
}

# Diagnostic Settings for Blob Service
resource "azurerm_monitor_diagnostic_setting" "blob_service" {
  name               = "${var.project_name}-blob-diagnostics"
  target_resource_id = "${azurerm_storage_account.data.id}/blobServices/default/"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  enabled_log {
    category = "StorageRead"
  }

  enabled_log {
    category = "StorageWrite"
  }

  enabled_log {
    category = "StorageDelete"
  }

  metric {
    category = "Transaction"
    enabled  = true
  }

  metric {
    category = "Capacity"
    enabled  = true
  }
}

# Azure Monitor Alerts for Storage
resource "azurerm_monitor_metric_alert" "storage_availability" {
  name                = "${var.project_name}-storage-availability"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_storage_account.data.id]
  description         = "Alert when storage availability drops"
  severity            = 1
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Storage/storageAccounts"
    metric_name      = "Availability"
    aggregation      = "Average"
    operator         = "LessThan"
    threshold        = 99
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

resource "azurerm_monitor_metric_alert" "storage_latency" {
  name                = "${var.project_name}-storage-high-latency"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_storage_account.data.id]
  description         = "Alert when storage latency is high"
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Storage/storageAccounts"
    metric_name      = "SuccessE2ELatency"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 1000  # 1 second in milliseconds
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

# Store Storage Account connection string in Key Vault
resource "azurerm_key_vault_secret" "storage_connection_string" {
  name         = "storage-connection-string"
  value        = azurerm_storage_account.data.primary_connection_string
  key_vault_id = azurerm_key_vault.dr.id

  depends_on = [azurerm_key_vault_access_policy.terraform]

  tags = var.tags
}

resource "azurerm_key_vault_secret" "storage_account_key" {
  name         = "storage-account-key"
  value        = azurerm_storage_account.data.primary_access_key
  key_vault_id = azurerm_key_vault.dr.id

  depends_on = [azurerm_key_vault_access_policy.terraform]

  tags = var.tags
}
