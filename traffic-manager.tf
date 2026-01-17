# Azure Traffic Manager Configuration
# Global DNS load balancing with health-based failover

# Traffic Manager Profile
resource "azurerm_traffic_manager_profile" "dr" {
  name                   = "${var.project_name}-tm-profile"
  resource_group_name    = azurerm_resource_group.dr.name
  traffic_routing_method = "Priority"  # Primary-secondary failover
  profile_status         = "Enabled"

  dns_config {
    relative_name = var.project_name
    ttl           = 30  # Low TTL for fast failover
  }

  monitor_config {
    protocol                     = "HTTPS"
    port                         = 443
    path                         = "/health"
    interval_in_seconds          = 30
    timeout_in_seconds           = 10
    tolerated_number_of_failures = 3
    expected_status_code_ranges  = ["200-299"]
  }

  tags = var.tags
}

# Azure Endpoint (DR Site)
resource "azurerm_traffic_manager_azure_endpoint" "azure_dr" {
  name               = "azure-dr-endpoint"
  profile_id         = azurerm_traffic_manager_profile.dr.id
  target_resource_id = azurerm_public_ip.app_gateway.id
  priority           = 2  # Secondary priority (AWS is 1)
  weight             = 100
  enabled            = var.traffic_manager_azure_enabled

  # Custom headers for health probes
  custom_header {
    name  = "X-Health-Check"
    value = "TrafficManager"
  }
}

# Public IP for Application Gateway
resource "azurerm_public_ip" "app_gateway" {
  name                = "${var.project_name}-appgw-pip"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]

  tags = var.tags
}

# Application Gateway (Layer 7 load balancer)
resource "azurerm_application_gateway" "dr" {
  name                = "${var.project_name}-appgw"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  enable_http2        = true
  zones               = ["1", "2", "3"]

  sku {
    name     = "WAF_v2"
    tier     = "WAF_v2"
    capacity = var.app_gateway_capacity
  }

  gateway_ip_configuration {
    name      = "appgw-ip-config"
    subnet_id = azurerm_subnet.application_gateway.id
  }

  # Frontend configuration
  frontend_port {
    name = "https-port"
    port = 443
  }

  frontend_port {
    name = "http-port"
    port = 80
  }

  frontend_ip_configuration {
    name                 = "appgw-frontend-ip"
    public_ip_address_id = azurerm_public_ip.app_gateway.id
  }

  # Backend pool (AKS ingress)
  backend_address_pool {
    name = "aks-backend-pool"
  }

  # Backend HTTP settings
  backend_http_settings {
    name                  = "aks-backend-http-settings"
    cookie_based_affinity = "Enabled"
    port                  = 80
    protocol              = "Http"
    request_timeout       = 30
    probe_name            = "health-probe"
  }

  # Health probe
  probe {
    name                                      = "health-probe"
    protocol                                  = "Http"
    path                                      = "/health"
    interval                                  = 30
    timeout                                   = 30
    unhealthy_threshold                       = 3
    pick_host_name_from_backend_http_settings = false
    host                                      = var.application_hostname
    match {
      status_code = ["200-399"]
    }
  }

  # HTTP Listener (redirect to HTTPS)
  http_listener {
    name                           = "http-listener"
    frontend_ip_configuration_name = "appgw-frontend-ip"
    frontend_port_name             = "http-port"
    protocol                       = "Http"
  }

  # HTTPS Listener
  http_listener {
    name                           = "https-listener"
    frontend_ip_configuration_name = "appgw-frontend-ip"
    frontend_port_name             = "https-port"
    protocol                       = "Https"
    ssl_certificate_name           = "app-ssl-cert"
  }

  # SSL Certificate (placeholder - use Azure Key Vault in production)
  ssl_certificate {
    name     = "app-ssl-cert"
    data     = filebase64(var.ssl_certificate_path)
    password = var.ssl_certificate_password
  }

  # Request routing rule - HTTP to HTTPS redirect
  request_routing_rule {
    name                       = "http-redirect-rule"
    rule_type                  = "Basic"
    http_listener_name         = "http-listener"
    redirect_configuration_name = "http-to-https-redirect"
    priority                   = 100
  }

  # Request routing rule - HTTPS
  request_routing_rule {
    name                       = "https-routing-rule"
    rule_type                  = "Basic"
    http_listener_name         = "https-listener"
    backend_address_pool_name  = "aks-backend-pool"
    backend_http_settings_name = "aks-backend-http-settings"
    priority                   = 200
  }

  # Redirect configuration
  redirect_configuration {
    name                 = "http-to-https-redirect"
    redirect_type        = "Permanent"
    target_listener_name = "https-listener"
    include_path         = true
    include_query_string = true
  }

  # WAF configuration
  waf_configuration {
    enabled                  = true
    firewall_mode            = "Prevention"
    rule_set_type            = "OWASP"
    rule_set_version         = "3.2"
    file_upload_limit_mb     = 100
    max_request_body_size_kb = 128

    disabled_rule_group {
      rule_group_name = "REQUEST-942-APPLICATION-ATTACK-SQLI"
      rules           = []
    }
  }

  # Autoscale configuration
  autoscale_configuration {
    min_capacity = var.app_gateway_min_capacity
    max_capacity = var.app_gateway_max_capacity
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app_gateway.id]
  }

  tags = var.tags

  lifecycle {
    ignore_changes = [
      backend_address_pool,
      backend_http_settings,
      frontend_port,
      http_listener,
      probe,
      request_routing_rule,
      url_path_map,
      tags
    ]
  }
}

# User Assigned Identity for Application Gateway
resource "azurerm_user_assigned_identity" "app_gateway" {
  name                = "${var.project_name}-appgw-identity"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name

  tags = var.tags
}

# Key Vault Access Policy for Application Gateway
resource "azurerm_key_vault_access_policy" "app_gateway" {
  key_vault_id = azurerm_key_vault.dr.id
  tenant_id    = data.azurerm_client_config.current.tenant_id
  object_id    = azurerm_user_assigned_identity.app_gateway.principal_id

  secret_permissions = [
    "Get",
    "List"
  ]

  certificate_permissions = [
    "Get",
    "List"
  ]
}

# Diagnostic Settings for Application Gateway
resource "azurerm_monitor_diagnostic_setting" "app_gateway" {
  name                       = "${var.project_name}-appgw-diagnostics"
  target_resource_id         = azurerm_application_gateway.dr.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  enabled_log {
    category = "ApplicationGatewayAccessLog"
  }

  enabled_log {
    category = "ApplicationGatewayPerformanceLog"
  }

  enabled_log {
    category = "ApplicationGatewayFirewallLog"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}

# Azure Monitor Alerts for Application Gateway
resource "azurerm_monitor_metric_alert" "app_gateway_unhealthy_hosts" {
  name                = "${var.project_name}-appgw-unhealthy-hosts"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_application_gateway.dr.id]
  description         = "Alert when backend hosts are unhealthy"
  severity            = 1
  frequency           = "PT1M"
  window_size         = "PT5M"

  criteria {
    metric_namespace = "Microsoft.Network/applicationGateways"
    metric_name      = "UnhealthyHostCount"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 0
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

resource "azurerm_monitor_metric_alert" "app_gateway_response_time" {
  name                = "${var.project_name}-appgw-high-response-time"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_application_gateway.dr.id]
  description         = "Alert when response time is high"
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Network/applicationGateways"
    metric_name      = "BackendLastByteResponseTime"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 5000  # 5 seconds in milliseconds
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

resource "azurerm_monitor_metric_alert" "app_gateway_failed_requests" {
  name                = "${var.project_name}-appgw-failed-requests"
  resource_group_name = azurerm_resource_group.dr.name
  scopes              = [azurerm_application_gateway.dr.id]
  description         = "Alert when failed requests exceed threshold"
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Network/applicationGateways"
    metric_name      = "FailedRequests"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = 100
  }

  action {
    action_group_id = azurerm_monitor_action_group.dr.id
  }

  tags = var.tags
}

# Diagnostic Settings for Traffic Manager
resource "azurerm_monitor_diagnostic_setting" "traffic_manager" {
  name                       = "${var.project_name}-tm-diagnostics"
  target_resource_id         = azurerm_traffic_manager_profile.dr.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  enabled_log {
    category = "ProbeHealthStatusEvents"
  }

  metric {
    category = "AllMetrics"
    enabled  = true
  }
}
