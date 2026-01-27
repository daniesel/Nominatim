#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# This file is part of Nominatim. (https://nominatim.org)
#
# Copyright (C) 2026 by the Nominatim developer community.
# For a full list of authors see the git log.

# All-in-one script to populate n-grams for Docker container: letsride-nominatim
# Run this from the Nominatim root directory

set -e  # Exit on error

echo "================================================================"
echo "N-gram Population Script for letsride-nominatim"
echo "================================================================"
echo ""
echo "This will:"
echo "  1. Copy SQL and Python files to the container"
echo "  2. Install psycopg dependency"
echo "  3. Create database schema and functions"
echo "  4. Populate n-grams for 543,968 places (~15-30 minutes)"
echo ""
echo "Storage required: ~350-400 MB"
echo ""
read -p "Continue? (y/N) " -n 1 -r
echo ""
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 1
fi

echo ""
echo "Step 1/4: Copying files to container..."
docker cp lib-sql/ngram/schema.sql letsride-nominatim:/tmp/
docker cp lib-sql/ngram/functions.sql letsride-nominatim:/tmp/
docker cp utils/populate_ngrams.py letsride-nominatim:/tmp/
echo "✓ Files copied"

echo ""
echo "Step 2/4: Installing psycopg dependency..."
docker exec letsride-nominatim bash -c "pip3 install -q psycopg[binary]"
echo "✓ Dependencies installed"

echo ""
echo "Step 3/4: Creating database schema and functions..."
docker exec letsride-nominatim su postgres -c "psql nominatim -f /tmp/schema.sql"
docker exec letsride-nominatim su postgres -c "psql nominatim -f /tmp/functions.sql"
echo "✓ Schema created"

echo ""
echo "Step 4/4: Populating n-grams (this will take 15-30 minutes)..."
docker exec letsride-nominatim bash -c "python3 /tmp/populate_ngrams.py --dsn 'host=localhost port=5432 dbname=nominatim user=nominatim'"
echo "✓ N-grams populated"

echo ""
echo "================================================================"
echo "Verification"
echo "================================================================"
echo ""
docker exec letsride-nominatim su postgres -c "psql nominatim -c 'SELECT COUNT(*) as total_ngrams, COUNT(DISTINCT place_id) as places_with_ngrams, COUNT(DISTINCT ngram) as unique_ngrams FROM place_ngrams;'"

echo ""
echo "================================================================"
echo "Test Query"
echo "================================================================"
echo ""
echo "Testing search for 'kinshasa'..."
docker exec letsride-nominatim su postgres -c "psql nominatim -c \"SELECT place_id, name->'name' as name, class, type FROM search_places_by_substring('kinshasa', 5);\""

echo ""
echo "================================================================"
echo "✓ COMPLETE!"
echo "================================================================"
echo ""
echo "N-gram search is now enabled for your database."
echo ""
echo "Try these queries:"
echo "  - SELECT * FROM search_places_by_substring('goma', 10);"
echo "  - SELECT generate_ngrams('Lubumbashi');"
echo ""
echo "See lib-sql/ngram/README.md for more examples."
echo ""
