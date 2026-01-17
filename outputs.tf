# Outputs for Azure DR Site

# Resource Group Outputs
output "resource_group_name" {
  description = "Name of the resource group"
  value       = azurerm_resource_group.dr.name
}

output "resource_group_location" {
  description = "Location of the resource group"
  value       = azurerm_resource_group.dr.location
}

# Network Outputs
output "vnet_id" {
  description = "ID of the virtual network"
  value       = azurerm_virtual_network.dr.id
}

output "vnet_name" {
  description = "Name of the virtual network"
  value       = azurerm_virtual_network.dr.name
}

output "aks_subnet_id" {
  description = "ID of the AKS subnet"
  value       = azurerm_subnet.aks.id
}

output "database_subnet_id" {
  description = "ID of the database subnet"
  value       = azurerm_subnet.database.id
}

# AKS Outputs
output "aks_cluster_id" {
  description = "ID of the AKS cluster"
  value       = azurerm_kubernetes_cluster.dr.id
}

output "aks_cluster_name" {
  description = "Name of the AKS cluster"
  value       = azurerm_kubernetes_cluster.dr.name
}

output "aks_cluster_fqdn" {
  description = "FQDN of the AKS cluster"
  value       = azurerm_kubernetes_cluster.dr.fqdn
}

output "aks_cluster_endpoint" {
  description = "Endpoint of the AKS cluster"
  value       = azurerm_kubernetes_cluster.dr.kube_config[0].host
  sensitive   = true
}

output "aks_kubelet_identity_object_id" {
  description = "Object ID of the AKS kubelet identity"
  value       = azurerm_kubernetes_cluster.dr.kubelet_identity[0].object_id
}

output "aks_kubelet_identity_client_id" {
  description = "Client ID of the AKS kubelet identity"
  value       = azurerm_kubernetes_cluster.dr.kubelet_identity[0].client_id
}

output "aks_kube_config" {
  description = "Kubeconfig for the AKS cluster"
  value       = azurerm_kubernetes_cluster.dr.kube_config_raw
  sensitive   = true
}

# Azure SQL Outputs
output "sql_server_id" {
  description = "ID of the SQL server"
  value       = azurerm_mssql_server.dr.id
}

output "sql_server_fqdn" {
  description = "Fully qualified domain name of the SQL server"
  value       = azurerm_mssql_server.dr.fully_qualified_domain_name
}

output "sql_database_id" {
  description = "ID of the SQL database"
  value       = azurerm_mssql_database.dr.id
}

output "sql_database_name" {
  description = "Name of the SQL database"
  value       = azurerm_mssql_database.dr.name
}

# Storage Outputs
output "storage_account_id" {
  description = "ID of the storage account"
  value       = azurerm_storage_account.data.id
}

output "storage_account_name" {
  description = "Name of the storage account"
  value       = azurerm_storage_account.data.name
}

output "storage_primary_blob_endpoint" {
  description = "Primary blob endpoint of the storage account"
  value       = azurerm_storage_account.data.primary_blob_endpoint
}

output "storage_primary_connection_string" {
  description = "Primary connection string for the storage account"
  value       = azurerm_storage_account.data.primary_connection_string
  sensitive   = true
}

# Application Gateway Outputs
output "app_gateway_id" {
  description = "ID of the Application Gateway"
  value       = azurerm_application_gateway.dr.id
}

output "app_gateway_public_ip" {
  description = "Public IP address of the Application Gateway"
  value       = azurerm_public_ip.app_gateway.ip_address
}

output "app_gateway_fqdn" {
  description = "FQDN of the Application Gateway"
  value       = azurerm_public_ip.app_gateway.fqdn
}

# Traffic Manager Outputs
output "traffic_manager_profile_id" {
  description = "ID of the Traffic Manager profile"
  value       = azurerm_traffic_manager_profile.dr.id
}

output "traffic_manager_fqdn" {
  description = "FQDN of the Traffic Manager profile"
  value       = azurerm_traffic_manager_profile.dr.fqdn
}

output "traffic_manager_dns_name" {
  description = "DNS name of the Traffic Manager profile"
  value       = "${azurerm_traffic_manager_profile.dr.fqdn}"
}

# Container Registry Outputs
output "acr_id" {
  description = "ID of the Azure Container Registry"
  value       = azurerm_container_registry.dr.id
}

output "acr_name" {
  description = "Name of the Azure Container Registry"
  value       = azurerm_container_registry.dr.name
}

output "acr_login_server" {
  description = "Login server of the Azure Container Registry"
  value       = azurerm_container_registry.dr.login_server
}

# Key Vault Outputs
output "key_vault_id" {
  description = "ID of the Key Vault"
  value       = azurerm_key_vault.dr.id
}

output "key_vault_uri" {
  description = "URI of the Key Vault"
  value       = azurerm_key_vault.dr.vault_uri
}

output "key_vault_name" {
  description = "Name of the Key Vault"
  value       = azurerm_key_vault.dr.name
}

# Log Analytics Outputs
output "log_analytics_workspace_id" {
  description = "ID of the Log Analytics workspace"
  value       = azurerm_log_analytics_workspace.dr.id
}

output "log_analytics_workspace_name" {
  description = "Name of the Log Analytics workspace"
  value       = azurerm_log_analytics_workspace.dr.name
}

output "log_analytics_workspace_key" {
  description = "Primary shared key of the Log Analytics workspace"
  value       = azurerm_log_analytics_workspace.dr.primary_shared_key
  sensitive   = true
}

# Application Insights Outputs
output "application_insights_id" {
  description = "ID of Application Insights"
  value       = azurerm_application_insights.dr.id
}

output "application_insights_instrumentation_key" {
  description = "Instrumentation key for Application Insights"
  value       = azurerm_application_insights.dr.instrumentation_key
  sensitive   = true
}

output "application_insights_connection_string" {
  description = "Connection string for Application Insights"
  value       = azurerm_application_insights.dr.connection_string
  sensitive   = true
}

# Monitor Action Group Outputs
output "action_group_id" {
  description = "ID of the Monitor Action Group"
  value       = azurerm_monitor_action_group.dr.id
}

# Network Security Group Outputs
output "aks_nsg_id" {
  description = "ID of the AKS network security group"
  value       = azurerm_network_security_group.aks.id
}

output "database_nsg_id" {
  description = "ID of the database network security group"
  value       = azurerm_network_security_group.database.id
}

# Identity Outputs
output "aks_user_assigned_identity_id" {
  description = "ID of the AKS user assigned identity"
  value       = azurerm_user_assigned_identity.aks.id
}

output "aks_user_assigned_identity_client_id" {
  description = "Client ID of the AKS user assigned identity"
  value       = azurerm_user_assigned_identity.aks.client_id
}

output "app_gateway_user_assigned_identity_id" {
  description = "ID of the Application Gateway user assigned identity"
  value       = azurerm_user_assigned_identity.app_gateway.id
}

# Region and Subscription Information
output "azure_region" {
  description = "Azure region"
  value       = var.azure_region
}

output "subscription_id" {
  description = "Azure subscription ID"
  value       = data.azurerm_client_config.current.subscription_id
}

output "tenant_id" {
  description = "Azure tenant ID"
  value       = data.azurerm_client_config.current.tenant_id
}

# Application URL
output "application_url" {
  description = "Application URL via Traffic Manager"
  value       = "https://${azurerm_traffic_manager_profile.dr.fqdn}"
}

output "direct_application_url" {
  description = "Direct application URL via Application Gateway"
  value       = "https://${azurerm_public_ip.app_gateway.fqdn}"
}

# Standby Mode Status
output "aks_standby_mode" {
  description = "Indicates if AKS is in standby mode"
  value       = var.aks_standby_mode
}

output "traffic_manager_enabled" {
  description = "Indicates if Traffic Manager Azure endpoint is enabled"
  value       = var.traffic_manager_azure_enabled
}
