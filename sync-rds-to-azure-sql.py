#!/usr/bin/env python3
"""
Multi-Cloud DR Platform - Database Replication Script
Synchronizes data from AWS RDS PostgreSQL to Azure SQL Database
Supports both continuous replication and one-time sync
"""

import os
import sys
import json
import time
import psycopg2
import pyodbc
from datetime import datetime
from typing import Dict, List, Tuple

# Configuration
AWS_RDS_HOST = os.getenv('AWS_RDS_HOST')
AWS_RDS_PORT = int(os.getenv('AWS_RDS_PORT', '5432'))
AWS_RDS_DATABASE = os.getenv('AWS_RDS_DATABASE', 'productiondb')
AWS_RDS_USER = os.getenv('AWS_RDS_USER', 'dbadmin')
AWS_RDS_PASSWORD = os.getenv('AWS_RDS_PASSWORD')

AZURE_SQL_HOST = os.getenv('AZURE_SQL_HOST')
AZURE_SQL_DATABASE = os.getenv('AZURE_SQL_DATABASE', 'productiondb')
AZURE_SQL_USER = os.getenv('AZURE_SQL_USER', 'sqladmin')
AZURE_SQL_PASSWORD = os.getenv('AZURE_SQL_PASSWORD')

REPLICATION_INTERVAL = int(os.getenv('REPLICATION_INTERVAL', '60'))  # seconds
BATCH_SIZE = int(os.getenv('BATCH_SIZE', '1000'))
RPO_TARGET = 60  # seconds


class DatabaseReplicator:
    def __init__(self):
        self.pg_conn = None
        self.mssql_conn = None
        self.last_sync_time = None
        self.total_rows_synced = 0
        self.sync_errors = 0

    def connect_postgres(self):
        """Connect to AWS RDS PostgreSQL"""
        try:
            self.pg_conn = psycopg2.connect(
                host=AWS_RDS_HOST,
                port=AWS_RDS_PORT,
                database=AWS_RDS_DATABASE,
                user=AWS_RDS_USER,
                password=AWS_RDS_PASSWORD,
                connect_timeout=10
            )
            print(f"✓ Connected to AWS RDS PostgreSQL at {AWS_RDS_HOST}")
            return True
        except Exception as e:
            print(f"✗ Failed to connect to PostgreSQL: {e}")
            return False

    def connect_mssql(self):
        """Connect to Azure SQL Database"""
        try:
            connection_string = (
                f"DRIVER={{ODBC Driver 17 for SQL Server}};"
                f"SERVER={AZURE_SQL_HOST};"
                f"DATABASE={AZURE_SQL_DATABASE};"
                f"UID={AZURE_SQL_USER};"
                f"PWD={AZURE_SQL_PASSWORD};"
                f"Encrypt=yes;"
                f"TrustServerCertificate=no;"
                f"Connection Timeout=30;"
            )
            self.mssql_conn = pyodbc.connect(connection_string)
            print(f"✓ Connected to Azure SQL Database at {AZURE_SQL_HOST}")
            return True
        except Exception as e:
            print(f"✗ Failed to connect to Azure SQL: {e}")
            return False

    def get_table_list(self) -> List[str]:
        """Get list of tables to replicate"""
        try:
            cursor = self.pg_conn.cursor()
            cursor.execute("""
                SELECT table_name
                FROM information_schema.tables
                WHERE table_schema = 'public'
                AND table_type = 'BASE TABLE'
                ORDER BY table_name
            """)
            tables = [row[0] for row in cursor.fetchall()]
            cursor.close()
            return tables
        except Exception as e:
            print(f"Error getting table list: {e}")
            return []

    def get_table_schema(self, table_name: str) -> List[Dict]:
        """Get table schema from PostgreSQL"""
        try:
            cursor = self.pg_conn.cursor()
            cursor.execute("""
                SELECT column_name, data_type, character_maximum_length,
                       is_nullable, column_default
                FROM information_schema.columns
                WHERE table_schema = 'public'
                AND table_name = %s
                ORDER BY ordinal_position
            """, (table_name,))

            columns = []
            for row in cursor.fetchall():
                columns.append({
                    'name': row[0],
                    'type': row[1],
                    'max_length': row[2],
                    'nullable': row[3] == 'YES',
                    'default': row[4]
                })
            cursor.close()
            return columns
        except Exception as e:
            print(f"Error getting schema for {table_name}: {e}")
            return []

    def map_pg_to_mssql_type(self, pg_type: str, max_length: int = None) -> str:
        """Map PostgreSQL data type to SQL Server data type"""
        type_mapping = {
            'integer': 'INT',
            'bigint': 'BIGINT',
            'smallint': 'SMALLINT',
            'numeric': 'DECIMAL',
            'decimal': 'DECIMAL',
            'real': 'REAL',
            'double precision': 'FLOAT',
            'character varying': f'NVARCHAR({max_length if max_length else "MAX"})',
            'varchar': f'NVARCHAR({max_length if max_length else "MAX"})',
            'character': f'NCHAR({max_length if max_length else 1})',
            'text': 'NVARCHAR(MAX)',
            'boolean': 'BIT',
            'date': 'DATE',
            'timestamp': 'DATETIME2',
            'timestamp without time zone': 'DATETIME2',
            'timestamp with time zone': 'DATETIMEOFFSET',
            'time': 'TIME',
            'json': 'NVARCHAR(MAX)',
            'jsonb': 'NVARCHAR(MAX)',
            'uuid': 'UNIQUEIDENTIFIER',
            'bytea': 'VARBINARY(MAX)'
        }

        return type_mapping.get(pg_type.lower(), 'NVARCHAR(MAX)')

    def create_table_if_not_exists(self, table_name: str, columns: List[Dict]) -> bool:
        """Create table in Azure SQL if it doesn't exist"""
        try:
            cursor = self.mssql_conn.cursor()

            # Check if table exists
            cursor.execute("""
                SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES
                WHERE TABLE_NAME = ?
            """, (table_name,))

            if cursor.fetchone()[0] > 0:
                print(f"  Table {table_name} already exists")
                cursor.close()
                return True

            # Build CREATE TABLE statement
            column_defs = []
            for col in columns:
                mssql_type = self.map_pg_to_mssql_type(col['type'], col['max_length'])
                nullable = 'NULL' if col['nullable'] else 'NOT NULL'
                column_defs.append(f"[{col['name']}] {mssql_type} {nullable}")

            create_sql = f"""
                CREATE TABLE [{table_name}] (
                    {', '.join(column_defs)}
                )
            """

            cursor.execute(create_sql)
            self.mssql_conn.commit()
            cursor.close()
            print(f"  ✓ Created table {table_name}")
            return True

        except Exception as e:
            print(f"  ✗ Error creating table {table_name}: {e}")
            return False

    def sync_table(self, table_name: str, incremental: bool = True) -> Tuple[int, int]:
        """Sync data for a single table"""
        try:
            print(f"\nSyncing table: {table_name}")

            # Get PostgreSQL data
            pg_cursor = self.pg_conn.cursor()

            if incremental and 'updated_at' in [col['name'] for col in self.get_table_schema(table_name)]:
                # Incremental sync based on timestamp
                last_sync = self.last_sync_time or datetime(2000, 1, 1)
                pg_cursor.execute(
                    f"SELECT * FROM {table_name} WHERE updated_at > %s ORDER BY updated_at",
                    (last_sync,)
                )
                print(f"  Mode: Incremental (since {last_sync})")
            else:
                # Full sync
                pg_cursor.execute(f"SELECT * FROM {table_name}")
                print(f"  Mode: Full sync")

            # Get column names
            columns = [desc[0] for desc in pg_cursor.description]
            column_list = ', '.join([f'[{col}]' for col in columns])
            placeholders = ', '.join(['?' for _ in columns])

            # Fetch and insert in batches
            mssql_cursor = self.mssql_conn.cursor()
            rows_synced = 0
            errors = 0

            while True:
                rows = pg_cursor.fetchmany(BATCH_SIZE)
                if not rows:
                    break

                # Prepare batch insert
                insert_sql = f"""
                    MERGE {table_name} AS target
                    USING (VALUES ({placeholders})) AS source ({column_list})
                    ON target.id = source.id
                    WHEN MATCHED THEN
                        UPDATE SET {', '.join([f'target.[{col}] = source.[{col}]' for col in columns if col != 'id'])}
                    WHEN NOT MATCHED THEN
                        INSERT ({column_list})
                        VALUES ({column_list});
                """

                for row in rows:
                    try:
                        # Convert Python types to SQL Server compatible types
                        converted_row = []
                        for value in row:
                            if isinstance(value, dict) or isinstance(value, list):
                                converted_row.append(json.dumps(value))
                            else:
                                converted_row.append(value)

                        mssql_cursor.execute(insert_sql, converted_row)
                        rows_synced += 1
                    except Exception as e:
                        print(f"    Error syncing row: {e}")
                        errors += 1

                self.mssql_conn.commit()
                print(f"  Progress: {rows_synced} rows synced, {errors} errors")

            pg_cursor.close()
            mssql_cursor.close()

            print(f"  ✓ Completed: {rows_synced} rows synced")
            return rows_synced, errors

        except Exception as e:
            print(f"  ✗ Error syncing table {table_name}: {e}")
            return 0, 1

    def sync_all_tables(self, incremental: bool = True):
        """Sync all tables from PostgreSQL to Azure SQL"""
        sync_start = datetime.utcnow()
        print(f"\n{'='*60}")
        print(f"Database Replication Started: {sync_start.isoformat()}")
        print(f"Mode: {'Incremental' if incremental else 'Full Sync'}")
        print(f"{'='*60}")

        # Get list of tables
        tables = self.get_table_list()
        print(f"\nFound {len(tables)} tables to sync: {', '.join(tables)}\n")

        total_rows = 0
        total_errors = 0

        for table in tables:
            # Get schema and create table if needed
            schema = self.get_table_schema(table)
            if not schema:
                continue

            if not self.create_table_if_not_exists(table, schema):
                continue

            # Sync table data
            rows, errors = self.sync_table(table, incremental)
            total_rows += rows
            total_errors += errors

        sync_end = datetime.utcnow()
        sync_duration = (sync_end - sync_start).total_seconds()

        print(f"\n{'='*60}")
        print(f"Replication Completed")
        print(f"Duration: {sync_duration:.2f} seconds")
        print(f"Total Rows Synced: {total_rows}")
        print(f"Total Errors: {total_errors}")
        print(f"RPO Target: {RPO_TARGET} seconds")
        print(f"RPO Status: {'✓ WITHIN TARGET' if sync_duration < RPO_TARGET else '⚠ EXCEEDED TARGET'}")
        print(f"{'='*60}\n")

        self.last_sync_time = sync_start
        self.total_rows_synced += total_rows
        self.sync_errors += total_errors

        return total_rows, total_errors, sync_duration

    def run_continuous_replication(self):
        """Run continuous replication in a loop"""
        print(f"\n{'='*60}")
        print(f"Continuous Database Replication Started")
        print(f"Source: PostgreSQL at {AWS_RDS_HOST}")
        print(f"Target: Azure SQL at {AZURE_SQL_HOST}")
        print(f"Interval: {REPLICATION_INTERVAL} seconds")
        print(f"RPO Target: {RPO_TARGET} seconds")
        print(f"{'='*60}\n")

        # Initial full sync
        print("Performing initial full sync...")
        self.sync_all_tables(incremental=False)

        # Continuous incremental sync
        while True:
            try:
                time.sleep(REPLICATION_INTERVAL)
                self.sync_all_tables(incremental=True)

            except KeyboardInterrupt:
                print("\n\nReplication stopped by user")
                break
            except Exception as e:
                print(f"Error in replication loop: {e}")
                time.sleep(REPLICATION_INTERVAL)

    def close_connections(self):
        """Close database connections"""
        if self.pg_conn:
            self.pg_conn.close()
            print("✓ Closed PostgreSQL connection")
        if self.mssql_conn:
            self.mssql_conn.close()
            print("✓ Closed Azure SQL connection")


if __name__ == '__main__':
    import argparse

    parser = argparse.ArgumentParser(description='Replicate data from AWS RDS to Azure SQL')
    parser.add_argument('--mode', choices=['once', 'continuous'], default='continuous',
                        help='Replication mode')
    parser.add_argument('--full-sync', action='store_true',
                        help='Perform full sync instead of incremental')

    args = parser.parse_args()

    replicator = DatabaseReplicator()

    try:
        if not replicator.connect_postgres():
            sys.exit(1)

        if not replicator.connect_mssql():
            sys.exit(1)

        if args.mode == 'once':
            replicator.sync_all_tables(incremental=not args.full_sync)
        else:
            replicator.run_continuous_replication()

    except Exception as e:
        print(f"Fatal error: {e}")
        sys.exit(1)
    finally:
        replicator.close_connections()
