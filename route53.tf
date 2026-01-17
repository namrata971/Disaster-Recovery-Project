# Route 53 DNS and Health Check Configuration
# Intelligent DNS failover with health monitoring

# Route 53 Hosted Zone (assuming it exists - data source)
data "aws_route53_zone" "main" {
  name         = var.domain_name
  private_zone = false
}

# Health Check for Primary Site
resource "aws_route53_health_check" "primary_endpoint" {
  type              = "HTTPS"
  resource_path     = "/health"
  fqdn              = var.primary_endpoint_fqdn
  port              = 443
  failure_threshold = var.failover_threshold
  request_interval  = var.health_check_interval

  measure_latency = true
  enable_sni      = true

  tags = {
    Name = "${var.project_name}-primary-health-check"
  }
}

# CloudWatch Alarm for Health Check
resource "aws_cloudwatch_metric_alarm" "primary_endpoint_unhealthy" {
  alarm_name          = "${var.project_name}-primary-endpoint-unhealthy"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = var.failover_threshold
  metric_name         = "HealthCheckStatus"
  namespace           = "AWS/Route53"
  period              = 60
  statistic           = "Minimum"
  threshold           = 1
  alarm_description   = "Primary endpoint is unhealthy - failover imminent"
  alarm_actions       = [
    aws_sns_topic.alerts.arn,
    aws_sns_topic.dr_failover.arn
  ]

  dimensions = {
    HealthCheckId = aws_route53_health_check.primary_endpoint.id
  }

  treat_missing_data = "breaching"
}

# SNS Topic for DR Failover Alerts
resource "aws_sns_topic" "dr_failover" {
  name = "${var.project_name}-dr-failover-alerts"

  tags = {
    Name = "${var.project_name}-dr-failover-alerts"
  }
}

# SNS Topic Subscription for DR team
resource "aws_sns_topic_subscription" "dr_email" {
  topic_arn = aws_sns_topic.dr_failover.arn
  protocol  = "email"
  endpoint  = var.dr_team_email
}

# SNS Topic Subscription for Lambda failover trigger
resource "aws_sns_topic_subscription" "dr_lambda" {
  topic_arn = aws_sns_topic.dr_failover.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.failover_orchestrator.arn
}

# Primary DNS Record (Weighted routing with health check)
resource "aws_route53_record" "primary" {
  zone_id = data.aws_route53_zone.main.zone_id
  name    = var.application_subdomain
  type    = "A"

  set_identifier  = "primary-aws"
  health_check_id = aws_route53_health_check.primary_endpoint.id

  weighted_routing_policy {
    weight = 100
  }

  alias {
    name                   = aws_lb.application.dns_name
    zone_id                = aws_lb.application.zone_id
    evaluate_target_health = true
  }
}

# Application Load Balancer
resource "aws_lb" "application" {
  name               = "${var.project_name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id

  enable_deletion_protection       = true
  enable_cross_zone_load_balancing = true
  enable_http2                     = true
  enable_waf_fail_open            = false

  drop_invalid_header_fields = true

  access_logs {
    bucket  = aws_s3_bucket.logs.id
    prefix  = "alb-logs"
    enabled = true
  }

  tags = {
    Name = "${var.project_name}-alb"
  }
}

# Security Group for ALB
resource "aws_security_group" "alb" {
  name_prefix = "${var.project_name}-alb-"
  description = "Security group for application load balancer"
  vpc_id      = aws_vpc.primary.id

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow HTTPS from internet"
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow HTTP from internet (will redirect to HTTPS)"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound traffic"
  }

  tags = {
    Name = "${var.project_name}-alb-sg"
  }
}

# Allow ALB to communicate with EKS nodes
resource "aws_security_group_rule" "alb_to_eks_nodes" {
  description              = "Allow ALB to communicate with EKS nodes"
  from_port                = 0
  to_port                  = 65535
  protocol                 = "tcp"
  security_group_id        = aws_security_group.eks_nodes.id
  source_security_group_id = aws_security_group.alb.id
  type                     = "ingress"
}

# Target Group for EKS workloads
resource "aws_lb_target_group" "application" {
  name        = "${var.project_name}-tg"
  port        = 80
  protocol    = "HTTP"
  vpc_id      = aws_vpc.primary.id
  target_type = "ip"

  health_check {
    enabled             = true
    healthy_threshold   = 2
    interval            = 30
    matcher             = "200-399"
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    timeout             = 5
    unhealthy_threshold = 3
  }

  deregistration_delay = 30

  stickiness {
    type            = "lb_cookie"
    cookie_duration = 86400
    enabled         = true
  }

  tags = {
    Name = "${var.project_name}-target-group"
  }
}

# ACM Certificate (assuming it exists - data source)
data "aws_acm_certificate" "main" {
  domain      = var.domain_name
  statuses    = ["ISSUED"]
  most_recent = true
}

# HTTPS Listener
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.application.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS-1-2-2017-01"
  certificate_arn   = data.aws_acm_certificate.main.arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.application.arn
  }
}

# HTTP Listener (redirect to HTTPS)
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.application.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

# Lambda Function for Failover Orchestration
resource "aws_lambda_function" "failover_orchestrator" {
  filename         = "${path.module}/lambda/failover-orchestrator.zip"
  function_name    = "${var.project_name}-failover-orchestrator"
  role            = aws_iam_role.lambda_failover.arn
  handler         = "index.handler"
  source_code_hash = filebase64sha256("${path.module}/lambda/failover-orchestrator.zip")
  runtime         = "python3.11"
  timeout         = 300
  memory_size     = 512

  environment {
    variables = {
      PROJECT_NAME           = var.project_name
      AZURE_RESOURCE_GROUP   = var.azure_resource_group
      AZURE_REGION           = var.azure_region
      SNS_TOPIC_ARN          = aws_sns_topic.dr_failover.arn
      PRIMARY_HEALTH_CHECK_ID = aws_route53_health_check.primary_endpoint.id
    }
  }

  tags = {
    Name = "${var.project_name}-failover-orchestrator"
  }
}

# IAM Role for Lambda Failover Function
resource "aws_iam_role" "lambda_failover" {
  name = "${var.project_name}-lambda-failover-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_failover_basic" {
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
  role       = aws_iam_role.lambda_failover.name
}

resource "aws_iam_role_policy" "lambda_failover_additional" {
  name = "${var.project_name}-lambda-failover-policy"
  role = aws_iam_role.lambda_failover.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "route53:GetHealthCheckStatus",
          "route53:UpdateHealthCheck",
          "route53:ChangeResourceRecordSets"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "sns:Publish"
        ]
        Resource = aws_sns_topic.dr_failover.arn
      },
      {
        Effect = "Allow"
        Action = [
          "ssm:GetParameter",
          "ssm:GetParameters"
        ]
        Resource = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/${var.project_name}/*"
      },
      {
        Effect = "Allow"
        Action = [
          "cloudwatch:PutMetricData"
        ]
        Resource = "*"
      }
    ]
  })
}

# Lambda permission for SNS to invoke
resource "aws_lambda_permission" "sns_invoke" {
  statement_id  = "AllowExecutionFromSNS"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.failover_orchestrator.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.dr_failover.arn
}

# CloudWatch Log Group for Lambda
resource "aws_cloudwatch_log_group" "lambda_failover" {
  name              = "/aws/lambda/${aws_lambda_function.failover_orchestrator.function_name}"
  retention_in_days = var.cloudwatch_retention_days

  tags = {
    Name = "${var.project_name}-lambda-failover-logs"
  }
}
