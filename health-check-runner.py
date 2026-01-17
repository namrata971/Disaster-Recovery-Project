#!/usr/bin/env python3
"""
Multi-Cloud DR Platform - Comprehensive Health Check Runner
Performs continuous health monitoring across AWS and Azure environments
Detects failures and triggers automated failover when necessary
"""

import os
import sys
import json
import time
import boto3
import requests
from datetime import datetime
from typing import Dict, List, Tuple
from azure.identity import DefaultAzureCredential
from azure.mgmt.containerservice import ContainerServiceClient
from azure.mgmt.sql import SqlManagementClient
from azure.mgmt.network import NetworkManagementClient

# Configuration
PROJECT_NAME = os.getenv('PROJECT_NAME', 'multi-cloud-dr')
AWS_REGION = os.getenv('AWS_REGION', 'us-east-1')
AZURE_SUBSCRIPTION_ID = os.getenv('AZURE_SUBSCRIPTION_ID')
AZURE_RESOURCE_GROUP = os.getenv('AZURE_RESOURCE_GROUP', 'multi-cloud-dr-rg')
HEALTH_CHECK_INTERVAL = int(os.getenv('HEALTH_CHECK_INTERVAL', '30'))
FAILURE_THRESHOLD = int(os.getenv('FAILURE_THRESHOLD', '3'))
ENABLE_AUTO_FAILOVER = os.getenv('ENABLE_AUTO_FAILOVER', 'false').lower() == 'true'

# AWS Clients
cloudwatch = boto3.client('cloudwatch', region_name=AWS_REGION)
route53 = boto3.client('route53')
eks = boto3.client('eks', region_name=AWS_REGION)
rds = boto3.client('rds', region_name=AWS_REGION)
elasticache = boto3.client('elasticache', region_name=AWS_REGION)
sns = boto3.client('sns', region_name=AWS_REGION)

# Azure Clients
azure_credential = DefaultAzureCredential()
aks_client = ContainerServiceClient(azure_credential, AZURE_SUBSCRIPTION_ID)
sql_client = SqlManagementClient(azure_credential, AZURE_SUBSCRIPTION_ID)
network_client = NetworkManagementClient(azure_credential, AZURE_SUBSCRIPTION_ID)


class HealthCheckResult:
    def __init__(self, component: str, healthy: bool, message: str, latency_ms: float = 0):
        self.component = component
        self.healthy = healthy
        self.message = message
        self.latency_ms = latency_ms
        self.timestamp = datetime.utcnow().isoformat()

    def to_dict(self):
        return {
            'component': self.component,
            'healthy': self.healthy,
            'message': self.message,
            'latency_ms': self.latency_ms,
            'timestamp': self.timestamp
        }


class MultiCloudHealthChecker:
    def __init__(self):
        self.failure_counts = {
            'aws_primary': 0,
            'azure_dr': 0
        }

    def check_aws_eks(self) -> HealthCheckResult:
        """Check AWS EKS cluster health"""
        try:
            start_time = time.time()
            response = eks.describe_cluster(name='primary-eks-cluster')
            latency = (time.time() - start_time) * 1000

            cluster_status = response['cluster']['status']

            if cluster_status == 'ACTIVE':
                return HealthCheckResult(
                    'AWS-EKS',
                    True,
                    f"EKS cluster is {cluster_status}",
                    latency
                )
            else:
                return HealthCheckResult(
                    'AWS-EKS',
                    False,
                    f"EKS cluster status: {cluster_status}",
                    latency
                )
        except Exception as e:
            return HealthCheckResult('AWS-EKS', False, f"Error: {str(e)}")

    def check_aws_rds(self) -> HealthCheckResult:
        """Check AWS RDS database health"""
        try:
            start_time = time.time()
            response = rds.describe_db_instances(
                DBInstanceIdentifier=f'{PROJECT_NAME}-postgres'
            )
            latency = (time.time() - start_time) * 1000

            db_status = response['DBInstances'][0]['DBInstanceStatus']
            multi_az = response['DBInstances'][0]['MultiAZ']

            if db_status == 'available' and multi_az:
                return HealthCheckResult(
                    'AWS-RDS',
                    True,
                    f"RDS is {db_status}, Multi-AZ: {multi_az}",
                    latency
                )
            else:
                return HealthCheckResult(
                    'AWS-RDS',
                    False,
                    f"RDS status: {db_status}, Multi-AZ: {multi_az}",
                    latency
                )
        except Exception as e:
            return HealthCheckResult('AWS-RDS', False, f"Error: {str(e)}")

    def check_aws_elasticache(self) -> HealthCheckResult:
        """Check AWS ElastiCache Redis health"""
        try:
            start_time = time.time()
            response = elasticache.describe_replication_groups(
                ReplicationGroupId=f'{PROJECT_NAME}-redis'
            )
            latency = (time.time() - start_time) * 1000

            status = response['ReplicationGroups'][0]['Status']

            if status == 'available':
                return HealthCheckResult(
                    'AWS-Redis',
                    True,
                    f"Redis cluster is {status}",
                    latency
                )
            else:
                return HealthCheckResult(
                    'AWS-Redis',
                    False,
                    f"Redis status: {status}",
                    latency
                )
        except Exception as e:
            return HealthCheckResult('AWS-Redis', False, f"Error: {str(e)}")

    def check_aws_application_endpoint(self) -> HealthCheckResult:
        """Check AWS application endpoint health"""
        try:
            start_time = time.time()
            response = requests.get(
                'https://app.example.com/health',
                timeout=10,
                verify=True
            )
            latency = (time.time() - start_time) * 1000

            if response.status_code == 200:
                return HealthCheckResult(
                    'AWS-App-Endpoint',
                    True,
                    f"HTTP {response.status_code}",
                    latency
                )
            else:
                return HealthCheckResult(
                    'AWS-App-Endpoint',
                    False,
                    f"HTTP {response.status_code}",
                    latency
                )
        except requests.exceptions.RequestException as e:
            return HealthCheckResult('AWS-App-Endpoint', False, f"Error: {str(e)}")

    def check_azure_aks(self) -> HealthCheckResult:
        """Check Azure AKS cluster health"""
        try:
            start_time = time.time()
            cluster = aks_client.managed_clusters.get(
                AZURE_RESOURCE_GROUP,
                f'{PROJECT_NAME}-aks'
            )
            latency = (time.time() - start_time) * 1000

            provisioning_state = cluster.provisioning_state
            power_state = cluster.power_state.code if cluster.power_state else 'Unknown'

            if provisioning_state == 'Succeeded' and power_state == 'Running':
                return HealthCheckResult(
                    'Azure-AKS',
                    True,
                    f"AKS is {provisioning_state}, {power_state}",
                    latency
                )
            else:
                return HealthCheckResult(
                    'Azure-AKS',
                    False,
                    f"AKS: {provisioning_state}, {power_state}",
                    latency
                )
        except Exception as e:
            return HealthCheckResult('Azure-AKS', False, f"Error: {str(e)}")

    def check_azure_sql(self) -> HealthCheckResult:
        """Check Azure SQL database health"""
        try:
            start_time = time.time()
            database = sql_client.databases.get(
                AZURE_RESOURCE_GROUP,
                f'{PROJECT_NAME}-sqlserver',
                'productiondb'
            )
            latency = (time.time() - start_time) * 1000

            status = database.status

            if status == 'Online':
                return HealthCheckResult(
                    'Azure-SQL',
                    True,
                    f"SQL Database is {status}",
                    latency
                )
            else:
                return HealthCheckResult(
                    'Azure-SQL',
                    False,
                    f"SQL status: {status}",
                    latency
                )
        except Exception as e:
            return HealthCheckResult('Azure-SQL', False, f"Error: {str(e)}")

    def check_all_aws(self) -> List[HealthCheckResult]:
        """Run all AWS health checks"""
        print(f"[{datetime.utcnow().isoformat()}] Checking AWS primary site health...")

        results = [
            self.check_aws_eks(),
            self.check_aws_rds(),
            self.check_aws_elasticache(),
            self.check_aws_application_endpoint()
        ]

        return results

    def check_all_azure(self) -> List[HealthCheckResult]:
        """Run all Azure health checks"""
        print(f"[{datetime.utcnow().isoformat()}] Checking Azure DR site health...")

        results = [
            self.check_azure_aks(),
            self.check_azure_sql()
        ]

        return results

    def publish_metrics(self, results: List[HealthCheckResult], site: str):
        """Publish health check results to CloudWatch"""
        for result in results:
            try:
                cloudwatch.put_metric_data(
                    Namespace=f'{PROJECT_NAME}/HealthChecks',
                    MetricData=[
                        {
                            'MetricName': f'{result.component}-Health',
                            'Value': 1 if result.healthy else 0,
                            'Unit': 'None',
                            'Timestamp': datetime.utcnow(),
                            'Dimensions': [
                                {'Name': 'Site', 'Value': site},
                                {'Name': 'Component', 'Value': result.component}
                            ]
                        },
                        {
                            'MetricName': f'{result.component}-Latency',
                            'Value': result.latency_ms,
                            'Unit': 'Milliseconds',
                            'Timestamp': datetime.utcnow(),
                            'Dimensions': [
                                {'Name': 'Site', 'Value': site},
                                {'Name': 'Component', 'Value': result.component}
                            ]
                        }
                    ]
                )
            except Exception as e:
                print(f"Error publishing metrics for {result.component}: {e}")

    def evaluate_site_health(self, results: List[HealthCheckResult]) -> Tuple[bool, str]:
        """Evaluate overall site health"""
        total = len(results)
        healthy = sum(1 for r in results if r.healthy)
        unhealthy_components = [r.component for r in results if not r.healthy]

        health_percentage = (healthy / total) * 100 if total > 0 else 0

        if health_percentage >= 75:
            return True, f"{healthy}/{total} components healthy ({health_percentage:.1f}%)"
        else:
            return False, f"Only {healthy}/{total} healthy. Failed: {', '.join(unhealthy_components)}"

    def trigger_failover(self, reason: str):
        """Trigger automated failover to Azure"""
        print(f"\n{'='*60}")
        print(f"TRIGGERING AUTOMATED FAILOVER TO AZURE")
        print(f"Reason: {reason}")
        print(f"Time: {datetime.utcnow().isoformat()}")
        print(f"{'='*60}\n")

        # Send SNS notification
        try:
            sns_topic_arn = os.getenv('DR_FAILOVER_SNS_TOPIC_ARN')
            if sns_topic_arn:
                sns.publish(
                    TopicArn=sns_topic_arn,
                    Subject='🚨 AUTOMATED FAILOVER TRIGGERED',
                    Message=f"""
AUTOMATED DISASTER RECOVERY FAILOVER

Reason: {reason}
Timestamp: {datetime.utcnow().isoformat()}
Failure Threshold: {FAILURE_THRESHOLD} consecutive failures detected

The system is now executing automated failover to Azure DR site.
Expected completion time: < 5 minutes

This is an automated message from the DR platform health monitoring system.
                    """
                )
                print("✓ SNS notification sent")
        except Exception as e:
            print(f"✗ Failed to send SNS notification: {e}")

        # Execute Ansible failover playbook
        if ENABLE_AUTO_FAILOVER:
            try:
                import subprocess
                print("Executing failover playbook...")
                result = subprocess.run(
                    ['ansible-playbook', '../ansible/failover-to-azure.yml'],
                    capture_output=True,
                    text=True,
                    timeout=600  # 10 minute timeout
                )

                if result.returncode == 0:
                    print("✓ Failover playbook completed successfully")
                    print(result.stdout)
                else:
                    print("✗ Failover playbook failed")
                    print(result.stderr)
            except Exception as e:
                print(f"✗ Failed to execute failover playbook: {e}")
        else:
            print("⚠ Auto-failover is DISABLED. Manual intervention required.")

    def run_continuous_monitoring(self):
        """Run continuous health monitoring"""
        print(f"\n{'='*60}")
        print(f"Multi-Cloud DR Platform - Health Monitor Started")
        print(f"Interval: {HEALTH_CHECK_INTERVAL}s")
        print(f"Failure Threshold: {FAILURE_THRESHOLD}")
        print(f"Auto-Failover: {'ENABLED' if ENABLE_AUTO_FAILOVER else 'DISABLED'}")
        print(f"{'='*60}\n")

        while True:
            try:
                # Check AWS primary site
                aws_results = self.check_all_aws()
                aws_healthy, aws_message = self.evaluate_site_health(aws_results)

                # Check Azure DR site
                azure_results = self.check_all_azure()
                azure_healthy, azure_message = self.evaluate_site_health(azure_results)

                # Publish metrics
                self.publish_metrics(aws_results, 'AWS-Primary')
                self.publish_metrics(azure_results, 'Azure-DR')

                # Display results
                print(f"\n[{datetime.utcnow().isoformat()}] Health Check Results:")
                print(f"  AWS Primary:  {'✓ HEALTHY' if aws_healthy else '✗ UNHEALTHY'} - {aws_message}")
                print(f"  Azure DR:     {'✓ HEALTHY' if azure_healthy else '✗ UNHEALTHY'} - {azure_message}")

                # Track failures
                if not aws_healthy:
                    self.failure_counts['aws_primary'] += 1
                    print(f"  ⚠ AWS failure count: {self.failure_counts['aws_primary']}/{FAILURE_THRESHOLD}")
                else:
                    self.failure_counts['aws_primary'] = 0

                # Trigger failover if threshold exceeded
                if self.failure_counts['aws_primary'] >= FAILURE_THRESHOLD:
                    if azure_healthy:
                        self.trigger_failover(f"AWS primary site unhealthy for {FAILURE_THRESHOLD} consecutive checks")
                        self.failure_counts['aws_primary'] = 0
                    else:
                        print(f"  🚨 CRITICAL: Both AWS and Azure sites are unhealthy!")
                        print(f"     Manual intervention required immediately!")

                # Wait for next check
                time.sleep(HEALTH_CHECK_INTERVAL)

            except KeyboardInterrupt:
                print("\n\nHealth monitoring stopped by user")
                break
            except Exception as e:
                print(f"Error in health check loop: {e}")
                time.sleep(HEALTH_CHECK_INTERVAL)


if __name__ == '__main__':
    checker = MultiCloudHealthChecker()
    checker.run_continuous_monitoring()
