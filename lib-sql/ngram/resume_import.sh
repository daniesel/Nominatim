#!/bin/bash
# Resume Nominatim Import Script
# This script handles resuming a Nominatim import from various states

set -e

# Configuration
NOMINATIM_VENV="/home/claude-user/projects/Nominatim/nominatim-venv"
PROJECT_DIR="/home/claude-user/projects/Nominatim/settings"
OSM_FILE="/home/claude-user/nominatim-data/kinshasa.osm.pbf"
#OSM_FILE="/home/claude-user/nominatim-data/congo-democratic-republic-latest.osm.pbf"
THREADS=4
LIB_SQL_DIR="${NOMINATIM_VENV}/lib/python3.12/site-packages/nominatim_db/resources/lib-sql"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Activate virtual environment
log_info "Activating virtual environment..."
source "${NOMINATIM_VENV}/bin/activate"

# Ensure ngram SQL files have correct names
ensure_ngram_files() {
    log_info "Checking ngram SQL files..."
    NGRAM_DIR="${LIB_SQL_DIR}/ngram"

    if [[ ! -f "${NGRAM_DIR}/ngram_functions.sql" ]]; then
        if [[ -f "${NGRAM_DIR}/functions.sql" ]]; then
            log_warn "Creating ngram_functions.sql from functions.sql"
            cp "${NGRAM_DIR}/functions.sql" "${NGRAM_DIR}/ngram_functions.sql"
        else
            log_error "Missing functions.sql in ${NGRAM_DIR}"
            exit 1
        fi
    fi

    if [[ ! -f "${NGRAM_DIR}/ngram_tables.sql" ]]; then
        if [[ -f "${NGRAM_DIR}/schema.sql" ]]; then
            log_warn "Creating ngram_tables.sql from schema.sql"
            cp "${NGRAM_DIR}/schema.sql" "${NGRAM_DIR}/ngram_tables.sql"
        else
            log_error "Missing schema.sql in ${NGRAM_DIR}"
            exit 1
        fi
    fi

    log_info "ngram SQL files OK"
}

# Check database status
check_db_status() {
    if psql -lqt | cut -d \| -f 1 | grep -qw nominatim; then
        echo "exists"
    else
        echo "missing"
    fi
}

# Main logic
main() {
    log_info "=== Nominatim Import Resume Script ==="

    # Ensure ngram files are in place
    ensure_ngram_files

    # Check if OSM file exists
    if [[ ! -f "${OSM_FILE}" ]]; then
        log_error "OSM file not found: ${OSM_FILE}"
        exit 1
    fi
    log_info "OSM file found: ${OSM_FILE}"

    # Check database status
    DB_STATUS=$(check_db_status)

    if [[ "$1" == "--fresh" ]]; then
        log_warn "Fresh import requested, dropping existing database..."
        dropdb nominatim 2>/dev/null || true
        DB_STATUS="missing"
    fi

    if [[ "${DB_STATUS}" == "exists" ]]; then
        log_info "Database 'nominatim' exists"

        # Try to determine where we left off
        echo ""
        echo "Options:"
        echo "  1) Continue from import-from-file (OSM data loading)"
        echo "  2) Continue from load-data"
        echo "  3) Continue from indexing"
        echo "  4) Continue from db-postprocess"
        echo "  5) Start fresh (drop and recreate database)"
        echo "  6) Exit"
        echo ""
        read -p "Select option [1-6]: " choice

        case $choice in
            1)
                log_info "Continuing from import-from-file..."
                nominatim import \
                    --osm-file "${OSM_FILE}" \
                    --threads ${THREADS} \
                    --continue import-from-file
                ;;
            2)
                log_info "Continuing from load-data..."
                nominatim import \
                    --osm-file "${OSM_FILE}" \
                    --threads ${THREADS} \
                    --continue load-data
                ;;
            3)
                log_info "Continuing from indexing..."
                nominatim import \
                    --osm-file "${OSM_FILE}" \
                    --threads ${THREADS} \
                    --continue indexing
                ;;
            4)
                log_info "Continuing from db-postprocess..."
                nominatim import \
                    --osm-file "${OSM_FILE}" \
                    --threads ${THREADS} \
                    --continue db-postprocess
                ;;
            5)
                log_warn "Dropping existing database..."
                dropdb nominatim
                log_info "Starting fresh import..."
                nominatim import \
                    --osm-file "${OSM_FILE}" \
                    --threads ${THREADS}
                ;;
            6)
                log_info "Exiting"
                exit 0
                ;;
            *)
                log_error "Invalid option"
                exit 1
                ;;
        esac
    else
        log_info "Database 'nominatim' does not exist, starting fresh import..."
        nominatim import \
            --osm-file "${OSM_FILE}" \
            --threads ${THREADS}
    fi

    log_info "=== Import completed successfully! ==="
}

# Run main with all arguments
main "$@"
