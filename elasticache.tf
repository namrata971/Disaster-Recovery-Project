# ElastiCache Redis Cluster
# High-performance caching layer with automatic failover

# Subnet Group for ElastiCache
resource "aws_elasticache_subnet_group" "redis" {
  name       = "${var.project_name}-redis-subnet-group"
  subnet_ids = aws_subnet.private[*].id

  tags = {
    Name = "${var.project_name}-redis-subnet-group"
  }
}

# Parameter Group for Redis
resource "aws_elasticache_parameter_group" "redis" {
  name   = "${var.project_name}-redis-params"
  family = "redis7"

  # Performance and reliability parameters
  parameter {
    name  = "maxmemory-policy"
    value = "allkeys-lru"
  }

  parameter {
    name  = "timeout"
    value = "300"
  }

  parameter {
    name  = "tcp-keepalive"
    value = "300"
  }

  parameter {
    name  = "maxmemory-samples"
    value = "10"
  }

  tags = {
    Name = "${var.project_name}-redis-params"
  }
}

# ElastiCache Replication Group (Redis Cluster)
resource "aws_elasticache_replication_group" "redis" {
  replication_group_id = "${var.project_name}-redis"
  description          = "Redis cluster for session and cache storage"

  # Engine configuration
  engine               = "redis"
  engine_version       = "7.0"
  node_type            = var.elasticache_node_type
  port                 = 6379
  parameter_group_name = aws_elasticache_parameter_group.redis.name

  # Cluster configuration
  num_cache_clusters         = var.elasticache_num_cache_nodes
  automatic_failover_enabled = true
  multi_az_enabled           = true

  # Network configuration
  subnet_group_name  = aws_elasticache_subnet_group.redis.name
  security_group_ids = [aws_security_group.elasticache.id]

  # Backup configuration
  snapshot_retention_limit = 5
  snapshot_window          = "03:00-05:00"
  maintenance_window       = "sun:05:00-sun:07:00"

  # Encryption
  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  auth_token_enabled         = true
  auth_token                 = random_password.redis_auth_token.result

  # Auto minor version upgrade
  auto_minor_version_upgrade = true

  # Logging
  log_delivery_configuration {
    destination      = aws_cloudwatch_log_group.redis_slow_log.name
    destination_type = "cloudwatch-logs"
    log_format       = "json"
    log_type         = "slow-log"
  }

  log_delivery_configuration {
    destination      = aws_cloudwatch_log_group.redis_engine_log.name
    destination_type = "cloudwatch-logs"
    log_format       = "json"
    log_type         = "engine-log"
  }

  # Notifications
  notification_topic_arn = aws_sns_topic.alerts.arn

  tags = {
    Name = "${var.project_name}-redis-cluster"
  }

  lifecycle {
    ignore_changes = [auth_token]
  }
}

# Random password for Redis authentication
resource "random_password" "redis_auth_token" {
  length  = 32
  special = true
}

# CloudWatch Log Groups for Redis
resource "aws_cloudwatch_log_group" "redis_slow_log" {
  name              = "/aws/elasticache/${var.project_name}/redis/slow-log"
  retention_in_days = var.cloudwatch_retention_days

  tags = {
    Name = "${var.project_name}-redis-slow-log"
  }
}

resource "aws_cloudwatch_log_group" "redis_engine_log" {
  name              = "/aws/elasticache/${var.project_name}/redis/engine-log"
  retention_in_days = var.cloudwatch_retention_days

  tags = {
    Name = "${var.project_name}-redis-engine-log"
  }
}

# CloudWatch Alarms for ElastiCache
resource "aws_cloudwatch_metric_alarm" "redis_cpu" {
  alarm_name          = "${var.project_name}-redis-high-cpu"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "CPUUtilization"
  namespace           = "AWS/ElastiCache"
  period              = 300
  statistic           = "Average"
  threshold           = 75
  alarm_description   = "This metric monitors Redis CPU utilization"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ReplicationGroupId = aws_elasticache_replication_group.redis.id
  }
}

resource "aws_cloudwatch_metric_alarm" "redis_memory" {
  alarm_name          = "${var.project_name}-redis-high-memory"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "DatabaseMemoryUsagePercentage"
  namespace           = "AWS/ElastiCache"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "This metric monitors Redis memory usage"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ReplicationGroupId = aws_elasticache_replication_group.redis.id
  }
}

resource "aws_cloudwatch_metric_alarm" "redis_evictions" {
  alarm_name          = "${var.project_name}-redis-evictions"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "Evictions"
  namespace           = "AWS/ElastiCache"
  period              = 300
  statistic           = "Sum"
  threshold           = 100
  alarm_description   = "This metric monitors Redis evictions"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ReplicationGroupId = aws_elasticache_replication_group.redis.id
  }
}

resource "aws_cloudwatch_metric_alarm" "redis_swap_usage" {
  alarm_name          = "${var.project_name}-redis-swap-usage"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "SwapUsage"
  namespace           = "AWS/ElastiCache"
  period              = 300
  statistic           = "Average"
  threshold           = 52428800  # 50 MB in bytes
  alarm_description   = "This metric monitors Redis swap usage"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ReplicationGroupId = aws_elasticache_replication_group.redis.id
  }
}

# SSM Parameters for Redis connection
resource "aws_ssm_parameter" "redis_endpoint" {
  name        = "/${var.project_name}/redis/endpoint"
  description = "Redis primary endpoint"
  type        = "String"
  value       = aws_elasticache_replication_group.redis.primary_endpoint_address

  tags = {
    Name = "${var.project_name}-redis-endpoint"
  }
}

resource "aws_ssm_parameter" "redis_reader_endpoint" {
  name        = "/${var.project_name}/redis/reader-endpoint"
  description = "Redis reader endpoint"
  type        = "String"
  value       = aws_elasticache_replication_group.redis.reader_endpoint_address

  tags = {
    Name = "${var.project_name}-redis-reader-endpoint"
  }
}

resource "aws_ssm_parameter" "redis_port" {
  name        = "/${var.project_name}/redis/port"
  description = "Redis port"
  type        = "String"
  value       = tostring(aws_elasticache_replication_group.redis.port)

  tags = {
    Name = "${var.project_name}-redis-port"
  }
}

resource "aws_ssm_parameter" "redis_auth_token" {
  name        = "/${var.project_name}/redis/auth-token"
  description = "Redis authentication token"
  type        = "SecureString"
  value       = random_password.redis_auth_token.result

  tags = {
    Name = "${var.project_name}-redis-auth-token"
  }

  lifecycle {
    ignore_changes = [value]
  }
}
