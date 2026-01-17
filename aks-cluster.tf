# Azure Kubernetes Service (AKS) Cluster Configuration
# Standby DR cluster that scales up during failover

# User Assigned Identity for AKS
resource "azurerm_user_assigned_identity" "aks" {
  name                = "${var.project_name}-aks-identity"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name

  tags = var.tags
}

# Role Assignment for AKS to manage resources
resource "azurerm_role_assignment" "aks_network" {
  scope                = azurerm_virtual_network.dr.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
}

resource "azurerm_role_assignment" "aks_acr" {
  scope                = azurerm_container_registry.dr.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_kubernetes_cluster.dr.kubelet_identity[0].object_id

  depends_on = [azurerm_kubernetes_cluster.dr]
}

# AKS Cluster
resource "azurerm_kubernetes_cluster" "dr" {
  name                      = "${var.project_name}-aks"
  location                  = azurerm_resource_group.dr.location
  resource_group_name       = azurerm_resource_group.dr.name
  dns_prefix                = "${var.project_name}-aks"
  kubernetes_version        = var.kubernetes_version
  sku_tier                  = "Standard"
  automatic_channel_upgrade = "patch"

  # Start in standby mode with minimal nodes
  default_node_pool {
    name                = "system"
    vm_size             = var.aks_system_node_size
    vnet_subnet_id      = azurerm_subnet.aks.id
    enable_auto_scaling = true
    min_count           = var.aks_standby_mode ? 1 : var.aks_system_min_count
    max_count           = var.aks_system_max_count
    node_count          = var.aks_standby_mode ? 1 : var.aks_system_node_count
    os_disk_size_gb     = 128
    os_disk_type        = "Managed"
    type                = "VirtualMachineScaleSets"
    zones               = ["1", "2", "3"]

    node_labels = {
      "nodepool-type" = "system"
      "environment"   = "dr"
      "mode"          = var.aks_standby_mode ? "standby" : "active"
    }

    tags = var.tags
  }

  # Identity
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks.id]
  }

  # Network Profile
  network_profile {
    network_plugin     = "azure"
    network_policy     = "azure"
    dns_service_ip     = var.aks_dns_service_ip
    service_cidr       = var.aks_service_cidr
    load_balancer_sku  = "standard"
    outbound_type      = "loadBalancer"
  }

  # Azure Active Directory Integration
  azure_active_directory_role_based_access_control {
    managed                = true
    admin_group_object_ids = var.aks_admin_group_object_ids
    azure_rbac_enabled     = true
  }

  # Add-ons
  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id
  }

  azure_policy_enabled = true

  key_vault_secrets_provider {
    secret_rotation_enabled  = true
    secret_rotation_interval = "2m"
  }

  # Monitoring
  monitor_metrics {
    annotations_allowed = null
    labels_allowed      = null
  }

  # Maintenance Window
  maintenance_window {
    allowed {
      day   = "Sunday"
      hours = [2, 3, 4]
    }
  }

  # Auto-scaler Profile
  auto_scaler_profile {
    balance_similar_node_groups      = true
    max_graceful_termination_sec     = 600
    scale_down_delay_after_add       = "10m"
    scale_down_delay_after_delete    = "10s"
    scale_down_delay_after_failure   = "3m"
    scan_interval                    = "10s"
    scale_down_unneeded              = "10m"
    scale_down_unready               = "20m"
    scale_down_utilization_threshold = 0.5
  }

  # Linux Profile for SSH access
  linux_profile {
    admin_username = var.aks_admin_username

    ssh_key {
      key_data = var.aks_ssh_public_key
    }
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-aks-cluster"
  })

  lifecycle {
    ignore_changes = [
      default_node_pool[0].node_count,
      default_node_pool[0].min_count
    ]
  }
}

# User Node Pool for application workloads
resource "azurerm_kubernetes_cluster_node_pool" "user" {
  name                  = "user"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.dr.id
  vm_size               = var.aks_user_node_size
  vnet_subnet_id        = azurerm_subnet.aks.id
  enable_auto_scaling   = true

  # Standby mode: 0 nodes, Active mode: normal scaling
  min_count = var.aks_standby_mode ? 0 : var.aks_user_min_count
  max_count = var.aks_user_max_count
  node_count = var.aks_standby_mode ? 0 : var.aks_user_node_count

  os_disk_size_gb = 128
  os_disk_type    = "Managed"
  zones           = ["1", "2", "3"]
  mode            = "User"

  node_labels = {
    "nodepool-type" = "user"
    "environment"   = "dr"
    "workload"      = "application"
    "mode"          = var.aks_standby_mode ? "standby" : "active"
  }

  node_taints = var.aks_standby_mode ? ["standby=true:NoSchedule"] : []

  tags = var.tags

  lifecycle {
    ignore_changes = [
      node_count,
      min_count
    ]
  }
}

# Key Vault Access Policy for AKS
resource "azurerm_key_vault_access_policy" "aks" {
  key_vault_id = azurerm_key_vault.dr.id
  tenant_id    = data.azurerm_client_config.current.tenant_id
  object_id    = azurerm_kubernetes_cluster.dr.kubelet_identity[0].object_id

  secret_permissions = [
    "Get",
    "List"
  ]

  depends_on = [azurerm_kubernetes_cluster.dr]
}

# Diagnostic Settings for AKS
resource "azurerm_monitor_diagnostic_setting" "aks" {
  name                       = "${var.project_name}-aks-diagnostics"
  target_resource_id         = azurerm_kubernetes_cluster.dr.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  enabled_log {
    category = "kube-apiserver"
  }

  enabled_log {
    category = "kube-audit"
  }

  enabled_log {
    category = "kube-audit-admin"
  }

  enabled_log {
    category = "kube-controller-manager"
  }

  enabled_log {
    category = "kube-scheduler"
  }

  enabled_log {
    category = "cluster-autoscaler"
  }

  enabled_log {
    category = "cloud-controller-manager"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}

# Azure Monitor Alert - AKS Node CPU
resource "azurerm_monitor_metric_alert" "aks_node_cpu" {
  name                = "${var.project_name}-aks-node-cpu"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_kubernetes_cluster.dr.id]
  description         = "Alert when AKS node CPU exceeds threshold"
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.ContainerService/managedClusters"
    metric_name      = "node_cpu_usage_percentage"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 80
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

# Azure Monitor Alert - AKS Node Memory
resource "azurerm_monitor_metric_alert" "aks_node_memory" {
  name                = "${var.project_name}-aks-node-memory"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_kubernetes_cluster.dr.id]
  description         = "Alert when AKS node memory exceeds threshold"
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.ContainerService/managedClusters"
    metric_name      = "node_memory_working_set_percentage"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 80
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

# Azure Monitor Alert - AKS Unschedulable Pods
resource "azurerm_monitor_metric_alert" "aks_unschedulable_pods" {
  name                = "${var.project_name}-aks-unschedulable-pods"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_kubernetes_cluster.dr.id]
  description         = "Alert when pods cannot be scheduled"
  severity            = 1
  frequency           = "PT1M"
  window_size         = "PT5M"

  criteria {
    metric_namespace = "Microsoft.ContainerService/managedClusters"
    metric_name      = "kube_pod_status_phase"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 0

    dimension {
      name     = "phase"
      operator = "Include"
      values   = ["Pending"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}
