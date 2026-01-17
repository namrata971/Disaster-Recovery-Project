#!/usr/bin/env python3
"""
Multi-Cloud DR Platform - Object Storage Replication
Synchronizes files from AWS S3 to Azure Blob Storage
Supports incremental sync based on modification time
"""

import os
import sys
import boto3
from datetime import datetime, timedelta
from azure.storage.blob import BlobServiceClient, BlobClient
from azure.core.exceptions import ResourceNotFoundError

# Configuration
AWS_S3_BUCKET = os.getenv('AWS_S3_BUCKET')
AWS_REGION = os.getenv('AWS_REGION', 'us-east-1')
AZURE_STORAGE_ACCOUNT = os.getenv('AZURE_STORAGE_ACCOUNT')
AZURE_STORAGE_KEY = os.getenv('AZURE_STORAGE_KEY')
AZURE_CONTAINER = os.getenv('AZURE_CONTAINER', 'application-data')
SYNC_INTERVAL = int(os.getenv('SYNC_INTERVAL', '300'))  # 5 minutes

# AWS S3 Client
s3_client = boto3.client('s3', region_name=AWS_REGION)

# Azure Blob Service Client
blob_service_client = BlobServiceClient(
    account_url=f"https://{AZURE_STORAGE_ACCOUNT}.blob.core.windows.net",
    credential=AZURE_STORAGE_KEY
)


class ObjectStorageReplicator:
    def __init__(self):
        self.total_files_synced = 0
        self.total_bytes_synced = 0
        self.sync_errors = 0
        self.last_sync_time = None

    def list_s3_objects(self, since: datetime = None):
        """List all objects in S3 bucket (with optional filter by modified date)"""
        try:
            paginator = s3_client.get_paginator('list_objects_v2')
            pages = paginator.paginate(Bucket=AWS_S3_BUCKET)

            objects = []
            for page in pages:
                if 'Contents' not in page:
                    continue

                for obj in page['Contents']:
                    # Filter by modification time if incremental sync
                    if since and obj['LastModified'].replace(tzinfo=None) <= since:
                        continue

                    objects.append({
                        'key': obj['Key'],
                        'size': obj['Size'],
                        'last_modified': obj['LastModified'],
                        'etag': obj['ETag']
                    })

            return objects

        except Exception as e:
            print(f"Error listing S3 objects: {e}")
            return []

    def list_azure_blobs(self):
        """List all blobs in Azure container"""
        try:
            container_client = blob_service_client.get_container_client(AZURE_CONTAINER)
            blobs = {}

            for blob in container_client.list_blobs():
                blobs[blob.name] = {
                    'size': blob.size,
                    'last_modified': blob.last_modified,
                    'etag': blob.etag
                }

            return blobs

        except Exception as e:
            print(f"Error listing Azure blobs: {e}")
            return {}

    def needs_sync(self, s3_obj: dict, azure_blobs: dict) -> bool:
        """Determine if an S3 object needs to be synced to Azure"""
        key = s3_obj['key']

        # If blob doesn't exist in Azure, sync it
        if key not in azure_blobs:
            return True

        azure_blob = azure_blobs[key]

        # If sizes are different, sync it
        if s3_obj['size'] != azure_blob['size']:
            return True

        # If S3 object is newer, sync it
        s3_modified = s3_obj['last_modified'].replace(tzinfo=None)
        azure_modified = azure_blob['last_modified'].replace(tzinfo=None)

        if s3_modified > azure_modified:
            return True

        return False

    def copy_object_to_azure(self, s3_key: str) -> bool:
        """Copy a single object from S3 to Azure Blob Storage"""
        try:
            # Download from S3
            response = s3_client.get_object(Bucket=AWS_S3_BUCKET, Key=s3_key)
            content = response['Body'].read()

            # Get metadata
            metadata = response.get('Metadata', {})
            content_type = response.get('ContentType', 'application/octet-stream')

            # Upload to Azure
            blob_client = blob_service_client.get_blob_client(
                container=AZURE_CONTAINER,
                blob=s3_key
            )

            blob_client.upload_blob(
                content,
                overwrite=True,
                content_settings={
                    'content_type': content_type
                },
                metadata=metadata
            )

            size_mb = len(content) / (1024 * 1024)
            print(f"  ✓ Synced: {s3_key} ({size_mb:.2f} MB)")

            self.total_files_synced += 1
            self.total_bytes_synced += len(content)

            return True

        except Exception as e:
            print(f"  ✗ Error syncing {s3_key}: {e}")
            self.sync_errors += 1
            return False

    def sync_objects(self, incremental: bool = True):
        """Sync objects from S3 to Azure Blob Storage"""
        sync_start = datetime.utcnow()

        print(f"\n{'='*60}")
        print(f"Object Storage Replication Started: {sync_start.isoformat()}")
        print(f"Source: S3 bucket '{AWS_S3_BUCKET}'")
        print(f"Target: Azure container '{AZURE_CONTAINER}'")
        print(f"Mode: {'Incremental' if incremental else 'Full Sync'}")
        print(f"{'='*60}\n")

        # Get S3 objects
        since = self.last_sync_time if incremental else None
        s3_objects = self.list_s3_objects(since=since)
        print(f"Found {len(s3_objects)} objects in S3")

        if not s3_objects:
            print("No new objects to sync")
            return

        # Get Azure blobs for comparison
        azure_blobs = self.list_azure_blobs()
        print(f"Found {len(azure_blobs)} blobs in Azure\n")

        # Determine which objects need syncing
        objects_to_sync = []
        for s3_obj in s3_objects:
            if not incremental or self.needs_sync(s3_obj, azure_blobs):
                objects_to_sync.append(s3_obj)

        print(f"Objects requiring sync: {len(objects_to_sync)}\n")

        if not objects_to_sync:
            print("All objects are up to date")
            self.last_sync_time = sync_start
            return

        # Sync objects
        files_synced_start = self.total_files_synced
        bytes_synced_start = self.total_bytes_synced

        for s3_obj in objects_to_sync:
            self.copy_object_to_azure(s3_obj['key'])

        sync_end = datetime.utcnow()
        sync_duration = (sync_end - sync_start).total_seconds()

        files_synced = self.total_files_synced - files_synced_start
        bytes_synced = self.total_bytes_synced - bytes_synced_start
        mb_synced = bytes_synced / (1024 * 1024)
        throughput_mbps = (mb_synced / sync_duration) if sync_duration > 0 else 0

        print(f"\n{'='*60}")
        print(f"Replication Completed")
        print(f"Duration: {sync_duration:.2f} seconds")
        print(f"Files Synced: {files_synced}")
        print(f"Data Transferred: {mb_synced:.2f} MB")
        print(f"Throughput: {throughput_mbps:.2f} MB/s")
        print(f"Errors: {self.sync_errors}")
        print(f"{'='*60}\n")

        self.last_sync_time = sync_start

    def run_continuous_sync(self):
        """Run continuous synchronization"""
        import time

        print(f"\n{'='*60}")
        print(f"Continuous Object Storage Replication Started")
        print(f"Source: S3 {AWS_S3_BUCKET}")
        print(f"Target: Azure {AZURE_CONTAINER}")
        print(f"Interval: {SYNC_INTERVAL} seconds")
        print(f"{'='*60}\n")

        # Initial full sync
        print("Performing initial full sync...")
        self.sync_objects(incremental=False)

        # Continuous incremental sync
        while True:
            try:
                time.sleep(SYNC_INTERVAL)
                self.sync_objects(incremental=True)

            except KeyboardInterrupt:
                print("\n\nReplication stopped by user")
                break
            except Exception as e:
                print(f"Error in sync loop: {e}")
                time.sleep(SYNC_INTERVAL)

    def verify_sync(self):
        """Verify that all S3 objects exist in Azure"""
        print(f"\n{'='*60}")
        print("Verifying Synchronization")
        print(f"{'='*60}\n")

        s3_objects = self.list_s3_objects()
        azure_blobs = self.list_azure_blobs()

        missing = []
        size_mismatch = []

        for s3_obj in s3_objects:
            key = s3_obj['key']

            if key not in azure_blobs:
                missing.append(key)
            elif s3_obj['size'] != azure_blobs[key]['size']:
                size_mismatch.append(key)

        print(f"Total S3 objects: {len(s3_objects)}")
        print(f"Total Azure blobs: {len(azure_blobs)}")
        print(f"Missing in Azure: {len(missing)}")
        print(f"Size mismatches: {len(size_mismatch)}")

        if missing:
            print(f"\nMissing objects:")
            for obj in missing[:10]:  # Show first 10
                print(f"  - {obj}")
            if len(missing) > 10:
                print(f"  ... and {len(missing) - 10} more")

        if size_mismatch:
            print(f"\nSize mismatches:")
            for obj in size_mismatch[:10]:
                print(f"  - {obj}")

        print(f"\n{'='*60}")
        if not missing and not size_mismatch:
            print("✓ Verification PASSED - All objects synced correctly")
        else:
            print("⚠ Verification FAILED - Some objects need attention")
        print(f"{'='*60}\n")


if __name__ == '__main__':
    import argparse

    parser = argparse.ArgumentParser(description='Replicate objects from S3 to Azure Blob Storage')
    parser.add_argument('--mode', choices=['once', 'continuous', 'verify'], default='continuous',
                        help='Sync mode')
    parser.add_argument('--full-sync', action='store_true',
                        help='Perform full sync instead of incremental')

    args = parser.parse_args()

    replicator = ObjectStorageReplicator()

    try:
        if args.mode == 'verify':
            replicator.verify_sync()
        elif args.mode == 'once':
            replicator.sync_objects(incremental=not args.full_sync)
        else:
            replicator.run_continuous_sync()

    except Exception as e:
        print(f"Fatal error: {e}")
        sys.exit(1)
