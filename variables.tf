# Variables for Azure DR Site

variable "azure_region" {
  description = "Azure region for DR site"
  type        = string
  default     = "East US 2"
}

variable "resource_group_name" {
  description = "Name of the Azure resource group"
  type        = string
  default     = "multi-cloud-dr-rg"
}

variable "project_name" {
  description = "Project name used for resource naming"
  type        = string
  default     = "multi-cloud-dr"
}

# Network Configuration
variable "vnet_address_space" {
  description = "Address space for the virtual network"
  type        = string
  default     = "10.1.0.0/16"
}

variable "aks_subnet_cidr" {
  description = "CIDR block for AKS subnet"
  type        = string
  default     = "10.1.0.0/20"
}

variable "database_subnet_cidr" {
  description = "CIDR block for database subnet"
  type        = string
  default     = "10.1.16.0/24"
}

variable "appgw_subnet_cidr" {
  description = "CIDR block for Application Gateway subnet"
  type        = string
  default     = "10.1.17.0/24"
}

# AKS Configuration
variable "kubernetes_version" {
  description = "Kubernetes version for AKS cluster"
  type        = string
  default     = "1.28"
}

variable "aks_system_node_size" {
  description = "VM size for AKS system node pool"
  type        = string
  default     = "Standard_D4s_v5"
}

variable "aks_user_node_size" {
  description = "VM size for AKS user node pool"
  type        = string
  default     = "Standard_D8s_v5"
}

variable "aks_standby_mode" {
  description = "Enable standby mode (minimal resources)"
  type        = bool
  default     = true
}

variable "aks_system_node_count" {
  description = "Number of system nodes in active mode"
  type        = number
  default     = 3
}

variable "aks_system_min_count" {
  description = "Minimum number of system nodes"
  type        = number
  default     = 3
}

variable "aks_system_max_count" {
  description = "Maximum number of system nodes"
  type        = number
  default     = 6
}

variable "aks_user_node_count" {
  description = "Number of user nodes in active mode"
  type        = number
  default     = 6
}

variable "aks_user_min_count" {
  description = "Minimum number of user nodes"
  type        = number
  default     = 3
}

variable "aks_user_max_count" {
  description = "Maximum number of user nodes"
  type        = number
  default     = 12
}

variable "aks_dns_service_ip" {
  description = "DNS service IP for AKS"
  type        = string
  default     = "10.2.0.10"
}

variable "aks_service_cidr" {
  description = "Service CIDR for AKS"
  type        = string
  default     = "10.2.0.0/16"
}

variable "aks_admin_username" {
  description = "Admin username for AKS nodes"
  type        = string
  default     = "azureuser"
}

variable "aks_ssh_public_key" {
  description = "SSH public key for AKS nodes"
  type        = string
}

variable "aks_admin_group_object_ids" {
  description = "Azure AD group object IDs for AKS admins"
  type        = list(string)
  default     = []
}

# Azure SQL Configuration
variable "sql_database_name" {
  description = "Name of the Azure SQL database"
  type        = string
  default     = "productiondb"
}

variable "sql_admin_username" {
  description = "Admin username for Azure SQL"
  type        = string
  default     = "sqladmin"
  sensitive   = true
}

variable "sql_admin_password" {
  description = "Admin password for Azure SQL"
  type        = string
  sensitive   = true
}

variable "sql_azuread_admin_login" {
  description = "Azure AD admin login for SQL"
  type        = string
}

variable "sql_azuread_admin_object_id" {
  description = "Azure AD admin object ID for SQL"
  type        = string
}

variable "sql_sku_name" {
  description = "SKU for Azure SQL Database"
  type        = string
  default     = "GP_Gen5_8"  # General Purpose, Gen5, 8 vCores
}

variable "sql_max_size_gb" {
  description = "Maximum size of SQL database in GB"
  type        = number
  default     = 500
}

variable "sql_read_scale_enabled" {
  description = "Enable read scale-out for SQL database"
  type        = bool
  default     = true
}

# Application Gateway Configuration
variable "app_gateway_capacity" {
  description = "Capacity of Application Gateway (1-125)"
  type        = number
  default     = 2
}

variable "app_gateway_min_capacity" {
  description = "Minimum capacity for Application Gateway autoscale"
  type        = number
  default     = 1
}

variable "app_gateway_max_capacity" {
  description = "Maximum capacity for Application Gateway autoscale"
  type        = number
  default     = 10
}

variable "ssl_certificate_path" {
  description = "Path to SSL certificate file"
  type        = string
}

variable "ssl_certificate_password" {
  description = "Password for SSL certificate"
  type        = string
  sensitive   = true
}

variable "application_hostname" {
  description = "Hostname for the application"
  type        = string
}

# Traffic Manager Configuration
variable "traffic_manager_azure_enabled" {
  description = "Enable Azure endpoint in Traffic Manager"
  type        = bool
  default     = false  # Start disabled, enable during failover
}

# Container Registry Configuration
variable "acr_geo_replication_location" {
  description = "Geo-replication location for Azure Container Registry"
  type        = string
  default     = "West US 2"
}

# Monitoring Configuration
variable "log_retention_days" {
  description = "Log retention period in days"
  type        = number
  default     = 30
}

# Email Configuration
variable "dr_team_email" {
  description = "Email address for DR team notifications"
  type        = string
}

# Tags
variable "tags" {
  description = "Tags to apply to all resources"
  type        = map(string)
  default     = {}
}

# AWS Integration Variables
variable "aws_primary_region" {
  description = "AWS primary region for integration"
  type        = string
  default     = "us-east-1"
}

variable "aws_s3_bucket_name" {
  description = "AWS S3 bucket name for replication"
  type        = string
}

variable "aws_rds_endpoint" {
  description = "AWS RDS endpoint for replication"
  type        = string
}
