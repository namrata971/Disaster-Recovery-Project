#!/usr/bin/env python3
"""
Multi-Cloud DR Platform - Compliance Reporting
Generates SOC 2 and ISO 27001 compliance reports
"""

import os
import json
import boto3
from datetime import datetime, timedelta
from typing import Dict, List

# Configuration
PROJECT_NAME = os.getenv('PROJECT_NAME', 'multi-cloud-dr')
AWS_REGION = os.getenv('AWS_REGION', 'us-east-1')
REPORT_OUTPUT_DIR = os.getenv('REPORT_OUTPUT_DIR', './compliance-reports')

# AWS Clients
config_client = boto3.client('config', region_name=AWS_REGION)
cloudtrail_client = boto3.client('cloudtrail', region_name=AWS_REGION)
securityhub_client = boto3.client('securityhub', region_name=AWS_REGION)


class ComplianceReporter:
    def __init__(self):
        self.findings = []
        self.passed_controls = 0
        self.failed_controls = 0
        self.report_date = datetime.utcnow()

    def check_encryption_at_rest(self) -> Dict:
        """SOC 2 CC6.1 - Verify encryption at rest"""
        controls = []

        # Check RDS encryption
        try:
            rds = boto3.client('rds', region_name=AWS_REGION)
            instances = rds.describe_db_instances()

            for db in instances['DBInstances']:
                encrypted = db.get('StorageEncrypted', False)
                controls.append({
                    'resource': f"RDS: {db['DBInstanceIdentifier']}",
                    'control': 'Encryption at Rest',
                    'status': 'PASS' if encrypted else 'FAIL',
                    'details': f"StorageEncrypted: {encrypted}"
                })

                if encrypted:
                    self.passed_controls += 1
                else:
                    self.failed_controls += 1
        except Exception as e:
            print(f"Error checking RDS encryption: {e}")

        # Check S3 encryption
        try:
            s3 = boto3.client('s3')
            buckets = s3.list_buckets()

            for bucket in buckets['Buckets']:
                try:
                    encryption = s3.get_bucket_encryption(Bucket=bucket['Name'])
                    encrypted = True
                except:
                    encrypted = False

                controls.append({
                    'resource': f"S3: {bucket['Name']}",
                    'control': 'Encryption at Rest',
                    'status': 'PASS' if encrypted else 'FAIL',
                    'details': f"Encryption: {encrypted}"
                })

                if encrypted:
                    self.passed_controls += 1
                else:
                    self.failed_controls += 1
        except Exception as e:
            print(f"Error checking S3 encryption: {e}")

        return {'control': 'Encryption at Rest', 'checks': controls}

    def check_backup_compliance(self) -> Dict:
        """SOC 2 CC6.2 - Verify backup procedures"""
        controls = []

        # Check RDS automated backups
        try:
            rds = boto3.client('rds', region_name=AWS_REGION)
            instances = rds.describe_db_instances()

            for db in instances['DBInstances']:
                backup_retention = db.get('BackupRetentionPeriod', 0)
                automated_backups = backup_retention > 0

                controls.append({
                    'resource': f"RDS: {db['DBInstanceIdentifier']}",
                    'control': 'Automated Backups',
                    'status': 'PASS' if automated_backups and backup_retention >= 7 else 'FAIL',
                    'details': f"Retention: {backup_retention} days (minimum 7 required)"
                })

                if automated_backups and backup_retention >= 7:
                    self.passed_controls += 1
                else:
                    self.failed_controls += 1
        except Exception as e:
            print(f"Error checking backups: {e}")

        return {'control': 'Backup Compliance', 'checks': controls}

    def check_logging_monitoring(self) -> Dict:
        """SOC 2 CC7.2 - Verify logging and monitoring"""
        controls = []

        # Check CloudTrail
        try:
            trails = cloudtrail_client.describe_trails()

            for trail in trails['trailList']:
                trail_status = cloudtrail_client.get_trail_status(Name=trail['TrailARN'])
                is_logging = trail_status['IsLogging']

                controls.append({
                    'resource': f"CloudTrail: {trail['Name']}",
                    'control': 'Audit Logging',
                    'status': 'PASS' if is_logging else 'FAIL',
                    'details': f"IsLogging: {is_logging}"
                })

                if is_logging:
                    self.passed_controls += 1
                else:
                    self.failed_controls += 1
        except Exception as e:
            print(f"Error checking CloudTrail: {e}")

        # Check VPC Flow Logs
        try:
            ec2 = boto3.client('ec2', region_name=AWS_REGION)
            vpcs = ec2.describe_vpcs()

            for vpc in vpcs['Vpcs']:
                flow_logs = ec2.describe_flow_logs(
                    Filters=[{'Name': 'resource-id', 'Values': [vpc['VpcId']]}]
                )

                has_flow_logs = len(flow_logs['FlowLogs']) > 0

                controls.append({
                    'resource': f"VPC: {vpc['VpcId']}",
                    'control': 'Network Flow Logs',
                    'status': 'PASS' if has_flow_logs else 'FAIL',
                    'details': f"Flow Logs Enabled: {has_flow_logs}"
                })

                if has_flow_logs:
                    self.passed_controls += 1
                else:
                    self.failed_controls += 1
        except Exception as e:
            print(f"Error checking VPC Flow Logs: {e}")

        return {'control': 'Logging and Monitoring', 'checks': controls}

    def check_access_controls(self) -> Dict:
        """ISO 27001 A.9.2 - Access control"""
        controls = []

        # Check IAM password policy
        try:
            iam = boto3.client('iam')
            policy = iam.get_account_password_policy()

            requirements = {
                'MinimumPasswordLength': policy['PasswordPolicy'].get('MinimumPasswordLength', 0) >= 14,
                'RequireSymbols': policy['PasswordPolicy'].get('RequireSymbols', False),
                'RequireNumbers': policy['PasswordPolicy'].get('RequireNumbers', False),
                'RequireUppercaseCharacters': policy['PasswordPolicy'].get('RequireUppercaseCharacters', False),
                'RequireLowercaseCharacters': policy['PasswordPolicy'].get('RequireLowercaseCharacters', False),
                'PasswordReusePrevention': policy['PasswordPolicy'].get('PasswordReusePrevention', 0) >= 5,
                'MaxPasswordAge': policy['PasswordPolicy'].get('MaxPasswordAge', 999) <= 90
            }

            all_pass = all(requirements.values())

            controls.append({
                'resource': 'IAM Password Policy',
                'control': 'Strong Password Requirements',
                'status': 'PASS' if all_pass else 'FAIL',
                'details': json.dumps(requirements)
            })

            if all_pass:
                self.passed_controls += 1
            else:
                self.failed_controls += 1
        except Exception as e:
            print(f"Error checking password policy: {e}")

        # Check MFA for root account
        try:
            iam = boto3.client('iam')
            summary = iam.get_account_summary()

            root_mfa = summary['SummaryMap'].get('AccountMFAEnabled', 0) == 1

            controls.append({
                'resource': 'Root Account',
                'control': 'MFA Enabled',
                'status': 'PASS' if root_mfa else 'FAIL',
                'details': f"MFA Enabled: {root_mfa}"
            })

            if root_mfa:
                self.passed_controls += 1
            else:
                self.failed_controls += 1
        except Exception as e:
            print(f"Error checking root MFA: {e}")

        return {'control': 'Access Controls', 'checks': controls}

    def check_dr_readiness(self) -> Dict:
        """ISO 27001 A.17.1 - Business continuity"""
        controls = []

        # Check DR automation exists
        import subprocess
        try:
            result = subprocess.run(
                ['ansible-playbook', '--list-tasks', '../ansible/failover-to-azure.yml'],
                capture_output=True,
                text=True,
                timeout=10
            )

            has_dr_playbook = result.returncode == 0

            controls.append({
                'resource': 'DR Automation',
                'control': 'Failover Playbook',
                'status': 'PASS' if has_dr_playbook else 'FAIL',
                'details': 'Failover playbook exists and is valid'
            })

            if has_dr_playbook:
                self.passed_controls += 1
            else:
                self.failed_controls += 1
        except Exception as e:
            print(f"Error checking DR playbook: {e}")

        # Check last DR test date (from CloudWatch metrics)
        try:
            cloudwatch = boto3.client('cloudwatch', region_name=AWS_REGION)
            end_time = datetime.utcnow()
            start_time = end_time - timedelta(days=90)

            response = cloudwatch.get_metric_statistics(
                Namespace=f'{PROJECT_NAME}/DR',
                MetricName='FailoverRTO',
                StartTime=start_time,
                EndTime=end_time,
                Period=86400,
                Statistics=['Average']
            )

            recent_test = len(response['Datapoints']) > 0
            days_since_test = (end_time - response['Datapoints'][0]['Timestamp']).days if recent_test else 999

            controls.append({
                'resource': 'DR Testing',
                'control': 'Quarterly DR Test',
                'status': 'PASS' if days_since_test < 90 else 'FAIL',
                'details': f"Days since last test: {days_since_test} (maximum 90 days)"
            })

            if days_since_test < 90:
                self.passed_controls += 1
            else:
                self.failed_controls += 1
        except Exception as e:
            print(f"Error checking DR test history: {e}")

        return {'control': 'DR Readiness', 'checks': controls}

    def generate_report(self):
        """Generate complete compliance report"""
        print(f"\n{'='*80}")
        print(f"Multi-Cloud DR Platform - Compliance Report")
        print(f"Generated: {self.report_date.isoformat()}")
        print(f"{'='*80}\n")

        # Run all checks
        checks = [
            self.check_encryption_at_rest(),
            self.check_backup_compliance(),
            self.check_logging_monitoring(),
            self.check_access_controls(),
            self.check_dr_readiness()
        ]

        # Generate report
        report = {
            'report_date': self.report_date.isoformat(),
            'project': PROJECT_NAME,
            'compliance_frameworks': ['SOC 2 Type II', 'ISO 27001:2013'],
            'summary': {
                'total_controls': self.passed_controls + self.failed_controls,
                'passed': self.passed_controls,
                'failed': self.failed_controls,
                'compliance_percentage': (self.passed_controls / (self.passed_controls + self.failed_controls) * 100) if (self.passed_controls + self.failed_controls) > 0 else 0
            },
            'checks': checks
        }

        # Print summary
        print(f"Summary:")
        print(f"  Total Controls Checked: {report['summary']['total_controls']}")
        print(f"  Passed: {report['summary']['passed']}")
        print(f"  Failed: {report['summary']['failed']}")
        print(f"  Compliance: {report['summary']['compliance_percentage']:.1f}%\n")

        # Print detailed results
        for check in checks:
            print(f"\n{check['control']}:")
            for item in check['checks']:
                status_icon = '✓' if item['status'] == 'PASS' else '✗'
                print(f"  {status_icon} {item['resource']}: {item['status']}")
                print(f"     {item['details']}")

        # Save report
        os.makedirs(REPORT_OUTPUT_DIR, exist_ok=True)
        report_filename = f"{REPORT_OUTPUT_DIR}/compliance-report-{self.report_date.strftime('%Y%m%d')}.json"

        with open(report_filename, 'w') as f:
            json.dump(report, f, indent=2)

        print(f"\n{'='*80}")
        print(f"Report saved to: {report_filename}")
        print(f"{'='*80}\n")

        return report


if __name__ == '__main__':
    reporter = ComplianceReporter()
    report = reporter.generate_report()

    # Exit with error if compliance is below 95%
    if report['summary']['compliance_percentage'] < 95:
        print(f"⚠ WARNING: Compliance below 95% threshold!")
        exit(1)
    else:
        print(f"✓ Compliance check passed!")
        exit(0)
