#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
#
# This file is part of Nominatim. (https://nominatim.org)
#
# Copyright (C) 2026 by the Nominatim developer community.
# For a full list of authors see the git log.
"""
Script to populate n-grams for existing places in the database.

This script reads all places from the placex table, generates trigrams
for their names, and populates the place_ngrams table to enable fast
substring search functionality.
"""

import sys
import os
import argparse
import logging
from pathlib import Path
from datetime import datetime, timedelta
import time

try:
    import psycopg
    from psycopg import sql
except ImportError:
    print("Error: psycopg is not installed. Please install it with: pip install psycopg[binary]")
    sys.exit(1)


# Set up logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(levelname)s - %(message)s',
    datefmt='%Y-%m-%d %H:%M:%S'
)
logger = logging.getLogger(__name__)


class NgramPopulator:
    """Handles the population of n-grams for existing database places."""

    def __init__(self, dsn: str, batch_size: int = 1000, resume: bool = True):
        """
        Initialize the n-gram populator.

        Args:
            dsn: PostgreSQL connection string
            batch_size: Number of places to process per batch
            resume: If True, skip places that already have n-grams
        """
        self.dsn = dsn
        self.batch_size = batch_size
        self.resume = resume
        self.conn = None
        self.total_places = 0
        self.processed = 0
        self.start_time = None

    def connect(self):
        """Establish database connection."""
        try:
            self.conn = psycopg.connect(self.dsn)
            self.conn.autocommit = False
            logger.info("Successfully connected to database")
            return True
        except Exception as e:
            logger.error(f"Failed to connect to database: {e}")
            return False

    def disconnect(self):
        """Close database connection."""
        if self.conn:
            self.conn.close()
            logger.info("Database connection closed")

    def check_schema(self) -> bool:
        """Check if place_ngrams table exists and SQL functions are available."""
        try:
            with self.conn.cursor() as cur:
                # Check if place_ngrams table exists
                cur.execute("""
                    SELECT EXISTS (
                        SELECT FROM information_schema.tables
                        WHERE table_schema = 'public'
                        AND table_name = 'place_ngrams'
                    );
                """)
                table_exists = cur.fetchone()[0]

                if not table_exists:
                    logger.error("place_ngrams table does not exist!")
                    logger.error("Please run the schema.sql script first:")
                    logger.error("  docker exec letsride-nominatim su postgres -c \"psql nominatim -f /path/to/lib-sql/ngram/schema.sql\"")
                    return False

                # Check if generate_ngrams_from_hstore function exists
                cur.execute("""
                    SELECT EXISTS (
                        SELECT FROM pg_proc
                        WHERE proname = 'generate_ngrams_from_hstore'
                    );
                """)
                function_exists = cur.fetchone()[0]

                if not function_exists:
                    logger.error("generate_ngrams_from_hstore function does not exist!")
                    logger.error("Please run the functions.sql script first:")
                    logger.error("  docker exec letsride-nominatim su postgres -c \"psql nominatim -f /path/to/lib-sql/ngram/functions.sql\"")
                    return False

                logger.info("Schema check passed: place_ngrams table and functions exist")
                return True

        except Exception as e:
            logger.error(f"Error checking schema: {e}")
            return False

    def get_total_places(self) -> int:
        """Get total count of places with names."""
        try:
            with self.conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM placex WHERE name IS NOT NULL;")
                count = cur.fetchone()[0]
                logger.info(f"Total places with names: {count:,}")
                return count
        except Exception as e:
            logger.error(f"Error counting places: {e}")
            return 0

    def get_already_processed(self) -> int:
        """Get count of places that already have n-grams."""
        try:
            with self.conn.cursor() as cur:
                cur.execute("""
                    SELECT COUNT(DISTINCT place_id) FROM place_ngrams;
                """)
                count = cur.fetchone()[0]
                if count > 0:
                    logger.info(f"Already processed places: {count:,}")
                return count
        except Exception as e:
            logger.error(f"Error counting processed places: {e}")
            return 0

    def process_batch(self, place_ids: list) -> tuple:
        """
        Process a batch of places and generate their n-grams.

        Args:
            place_ids: List of place_ids to process

        Returns:
            Tuple of (successful_count, error_count)
        """
        successful = 0
        errors = 0

        try:
            with self.conn.cursor() as cur:
                # Process each place in the batch
                for place_id in place_ids:
                    try:
                        # Get the place name
                        cur.execute(
                            "SELECT name FROM placex WHERE place_id = %s AND name IS NOT NULL;",
                            (place_id,)
                        )
                        result = cur.fetchone()

                        if not result:
                            continue

                        # Delete existing n-grams for this place (for resume functionality)
                        if self.resume:
                            cur.execute("DELETE FROM place_ngrams WHERE place_id = %s;", (place_id,))

                        # Insert new n-grams using the SQL function
                        cur.execute("""
                            INSERT INTO place_ngrams (place_id, ngram, name_key)
                            SELECT %s, ngram, name_key
                            FROM generate_ngrams_from_hstore(%s);
                        """, (place_id, result[0]))

                        successful += 1

                    except Exception as e:
                        logger.debug(f"Error processing place_id {place_id}: {e}")
                        errors += 1
                        continue

                # Commit the batch
                self.conn.commit()

        except Exception as e:
            logger.error(f"Error processing batch: {e}")
            self.conn.rollback()
            errors += len(place_ids)

        return successful, errors

    def estimate_completion(self, processed: int, total: int, elapsed_seconds: float) -> str:
        """
        Estimate time remaining.

        Args:
            processed: Number of places processed so far
            total: Total number of places
            elapsed_seconds: Seconds elapsed since start

        Returns:
            Formatted string with estimated completion time
        """
        if processed == 0:
            return "Calculating..."

        rate = processed / elapsed_seconds  # places per second
        remaining = total - processed
        seconds_remaining = remaining / rate if rate > 0 else 0

        eta = datetime.now() + timedelta(seconds=seconds_remaining)
        return f"{eta.strftime('%Y-%m-%d %H:%M:%S')} (in {timedelta(seconds=int(seconds_remaining))})"

    def populate(self):
        """Main method to populate n-grams for all places."""
        logger.info("Starting n-gram population process")
        self.start_time = time.time()

        # Get total count
        self.total_places = self.get_total_places()
        if self.total_places == 0:
            logger.warning("No places found with names. Nothing to process.")
            return

        # Check if resuming
        already_processed = 0
        if self.resume:
            already_processed = self.get_already_processed()

        try:
            with self.conn.cursor() as cur:
                # Get all place_ids that need processing
                if self.resume and already_processed > 0:
                    logger.info("Resume mode: skipping already processed places")
                    cur.execute("""
                        SELECT place_id FROM placex
                        WHERE name IS NOT NULL
                        AND place_id NOT IN (SELECT DISTINCT place_id FROM place_ngrams)
                        ORDER BY place_id;
                    """)
                else:
                    cur.execute("""
                        SELECT place_id FROM placex
                        WHERE name IS NOT NULL
                        ORDER BY place_id;
                    """)

                place_ids = [row[0] for row in cur.fetchall()]

            total_to_process = len(place_ids)
            logger.info(f"Places to process: {total_to_process:,}")

            if total_to_process == 0:
                logger.info("All places already have n-grams. Nothing to do.")
                return

            # Process in batches
            total_successful = 0
            total_errors = 0
            batch_num = 0

            for i in range(0, len(place_ids), self.batch_size):
                batch_num += 1
                batch = place_ids[i:i + self.batch_size]

                logger.info(f"Processing batch {batch_num} ({len(batch)} places)...")
                successful, errors = self.process_batch(batch)

                total_successful += successful
                total_errors += errors
                self.processed = total_successful + already_processed

                # Progress update
                elapsed = time.time() - self.start_time
                progress_pct = (self.processed / self.total_places) * 100
                eta = self.estimate_completion(self.processed - already_processed, total_to_process, elapsed)

                logger.info(
                    f"Progress: {self.processed:,} / {self.total_places:,} "
                    f"({progress_pct:.1f}%) | "
                    f"Batch: {successful} OK, {errors} errors | "
                    f"ETA: {eta}"
                )

            # Final summary
            elapsed = time.time() - self.start_time
            logger.info("=" * 70)
            logger.info("N-gram population completed!")
            logger.info(f"Total places processed: {total_successful:,}")
            logger.info(f"Total errors: {total_errors:,}")
            logger.info(f"Total time: {timedelta(seconds=int(elapsed))}")
            logger.info(f"Average rate: {total_successful / elapsed:.1f} places/second")

        except KeyboardInterrupt:
            logger.warning("Process interrupted by user")
            self.conn.rollback()
            raise
        except Exception as e:
            logger.error(f"Fatal error during population: {e}")
            self.conn.rollback()
            raise

    def create_indexes(self):
        """Create indexes on the place_ngrams table if they don't exist."""
        logger.info("Checking and creating indexes...")

        indexes = [
            ("idx_place_ngrams_ngram", "CREATE INDEX IF NOT EXISTS idx_place_ngrams_ngram ON place_ngrams USING btree (ngram);"),
            ("idx_place_ngrams_place_id", "CREATE INDEX IF NOT EXISTS idx_place_ngrams_place_id ON place_ngrams USING btree (place_id);"),
            ("idx_place_ngrams_ngram_place_id", "CREATE INDEX IF NOT EXISTS idx_place_ngrams_ngram_place_id ON place_ngrams USING btree (ngram, place_id);"),
        ]

        try:
            with self.conn.cursor() as cur:
                for idx_name, idx_sql in indexes:
                    logger.info(f"Creating index: {idx_name}")
                    cur.execute(idx_sql)
                    self.conn.commit()
                    logger.info(f"Index {idx_name} created successfully")

            logger.info("All indexes created successfully")

        except Exception as e:
            logger.error(f"Error creating indexes: {e}")
            self.conn.rollback()

    def analyze_table(self):
        """Run ANALYZE on place_ngrams table to update statistics."""
        logger.info("Running ANALYZE on place_ngrams table...")
        try:
            old_autocommit = self.conn.autocommit
            self.conn.autocommit = True

            with self.conn.cursor() as cur:
                cur.execute("ANALYZE place_ngrams;")

            self.conn.autocommit = old_autocommit
            logger.info("ANALYZE completed successfully")

        except Exception as e:
            logger.error(f"Error running ANALYZE: {e}")

    def show_stats(self):
        """Show statistics about the populated n-grams."""
        logger.info("Gathering statistics...")

        try:
            with self.conn.cursor() as cur:
                # Total n-grams
                cur.execute("SELECT COUNT(*) FROM place_ngrams;")
                total_ngrams = cur.fetchone()[0]

                # Unique n-grams
                cur.execute("SELECT COUNT(DISTINCT ngram) FROM place_ngrams;")
                unique_ngrams = cur.fetchone()[0]

                # Places with n-grams
                cur.execute("SELECT COUNT(DISTINCT place_id) FROM place_ngrams;")
                places_with_ngrams = cur.fetchone()[0]

                # Average n-grams per place
                avg_ngrams = total_ngrams / places_with_ngrams if places_with_ngrams > 0 else 0

                # Table size
                cur.execute("""
                    SELECT pg_size_pretty(pg_total_relation_size('place_ngrams'));
                """)
                table_size = cur.fetchone()[0]

                logger.info("=" * 70)
                logger.info("N-gram Statistics:")
                logger.info(f"  Total n-grams: {total_ngrams:,}")
                logger.info(f"  Unique n-grams: {unique_ngrams:,}")
                logger.info(f"  Places with n-grams: {places_with_ngrams:,}")
                logger.info(f"  Average n-grams per place: {avg_ngrams:.1f}")
                logger.info(f"  Table size: {table_size}")
                logger.info("=" * 70)

        except Exception as e:
            logger.error(f"Error gathering statistics: {e}")


def get_dsn_from_env() -> str:
    """
    Get database connection string from environment variables.

    Checks for:
    - DATABASE_DSN
    - Individual components (PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD)
    """
    # First check for full DSN
    dsn = os.environ.get('DATABASE_DSN')
    if dsn:
        return dsn

    # Build DSN from components
    host = os.environ.get('PGHOST', 'localhost')
    port = os.environ.get('PGPORT', '5432')
    database = os.environ.get('PGDATABASE', 'nominatim')
    user = os.environ.get('PGUSER', 'nominatim')
    password = os.environ.get('PGPASSWORD', '')

    dsn_parts = [
        f"host={host}",
        f"port={port}",
        f"dbname={database}",
        f"user={user}",
    ]

    if password:
        dsn_parts.append(f"password={password}")

    return " ".join(dsn_parts)


def main():
    """Main entry point."""
    parser = argparse.ArgumentParser(
        description='Populate n-grams for existing places in Nominatim database',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  # Using DSN string
  python populate_ngrams.py --dsn "host=localhost port=5432 dbname=nominatim user=nominatim"

  # Using environment variables
  export PGHOST=localhost
  export PGDATABASE=nominatim
  export PGUSER=nominatim
  python populate_ngrams.py

  # In Docker container
  docker exec letsride-nominatim bash -c "cd /nominatim && python3 utils/populate_ngrams.py"

  # With custom batch size
  python populate_ngrams.py --batch-size 5000

  # Force reprocess all (no resume)
  python populate_ngrams.py --no-resume
        """
    )

    parser.add_argument(
        '--dsn',
        type=str,
        help='PostgreSQL connection string (default: from environment variables)'
    )

    parser.add_argument(
        '--batch-size',
        type=int,
        default=1000,
        help='Number of places to process per batch (default: 1000)'
    )

    parser.add_argument(
        '--no-resume',
        action='store_true',
        help='Reprocess all places, even if they already have n-grams'
    )

    parser.add_argument(
        '--skip-indexes',
        action='store_true',
        help='Skip index creation after population'
    )

    parser.add_argument(
        '--stats-only',
        action='store_true',
        help='Only show statistics, do not populate'
    )

    parser.add_argument(
        '-v', '--verbose',
        action='store_true',
        help='Enable verbose logging'
    )

    args = parser.parse_args()

    # Set log level
    if args.verbose:
        logging.getLogger().setLevel(logging.DEBUG)

    # Get DSN
    dsn = args.dsn or get_dsn_from_env()
    if not dsn:
        logger.error("No database connection information provided!")
        logger.error("Please provide --dsn or set environment variables (PGHOST, PGDATABASE, etc.)")
        sys.exit(1)

    logger.info(f"Using batch size: {args.batch_size}")
    logger.info(f"Resume mode: {not args.no_resume}")

    # Create populator
    populator = NgramPopulator(
        dsn=dsn,
        batch_size=args.batch_size,
        resume=not args.no_resume
    )

    # Connect to database
    if not populator.connect():
        sys.exit(1)

    try:
        # Check schema
        if not populator.check_schema():
            sys.exit(1)

        # Show stats only
        if args.stats_only:
            populator.show_stats()
            return

        # Populate n-grams
        populator.populate()

        # Create indexes
        if not args.skip_indexes:
            populator.create_indexes()

        # Analyze table
        populator.analyze_table()

        # Show final statistics
        populator.show_stats()

        logger.info("All done!")

    except KeyboardInterrupt:
        logger.warning("Interrupted by user")
        sys.exit(130)
    except Exception as e:
        logger.error(f"Fatal error: {e}", exc_info=args.verbose)
        sys.exit(1)
    finally:
        populator.disconnect()


if __name__ == '__main__':
    main()
