#!/bin/bash

set -e
set -u
set -o pipefail

SOURCE_DIR="${1:-}"
BACKUP_DIR="/backups"
LOG_FILE="/var/log/backup.log"
TIMESTAMP=$(date +"%Y-%m-%d_%H-%M-%S")
BACKUP_NAME=""
RETENTION_DAYS=7
ADMIN_EMAIL="admin@example.com"
MIN_FREE_SPACE_MB=100

log_message() {
    local level="$1"
    local message="$2"
    local log_time
    log_time=$(date +"%Y-%m-%d %H:%M:%S")
    echo "[$log_time] [$level] $message" | tee -a "$LOG_FILE"
}

send_email_alert() {
    local subject="$1"
    local body="$2"

    if command -v mail >/dev/null 2>&1; then
        echo "$body" | mail -s "$subject" "$ADMIN_EMAIL"
        log_message "INFO" "Email alert sent to $ADMIN_EMAIL"
    else
        log_message "WARNING" "'mail' command not found. Skipping email alert."
    fi
}

error_handler() {
    local exit_code=$?
    local line_no=$1
    local error_msg="Backup FAILED at line $line_no with exit code $exit_code"

    log_message "ERROR" "$error_msg"
    send_email_alert "Backup Failure Alert" "$error_msg on host $(hostname)"
    exit "$exit_code"
}

trap 'error_handler $LINENO' ERR

validate_input() {
    if [[ -z "$SOURCE_DIR" ]]; then
        log_message "ERROR" "No source folder provided. Usage: $0 /path/to/source"
        exit 1
    fi

    if [[ ! -d "$SOURCE_DIR" ]]; then
        log_message "ERROR" "Source folder '$SOURCE_DIR' does not exist."
        exit 2
    fi

    if [[ ! -r "$SOURCE_DIR" ]]; then
        log_message "ERROR" "Source folder '$SOURCE_DIR' is not readable. Check permissions."
        exit 3
    fi

    log_message "INFO" "Source folder validated: $SOURCE_DIR"
}

prepare_backup_dir() {
    if [[ ! -d "$BACKUP_DIR" ]]; then
        log_message "WARNING" "Backup directory '$BACKUP_DIR' missing. Creating it..."
        mkdir -p "$BACKUP_DIR"
        log_message "INFO" "Backup directory created: $BACKUP_DIR"
    fi
}

check_disk_space() {
    local available_mb
    available_mb=$(df -Pm "$BACKUP_DIR" | awk 'NR==2 {print $4}')

    if [[ "$available_mb" -lt "$MIN_FREE_SPACE_MB" ]]; then
        log_message "ERROR" "Disk full! Only ${available_mb}MB free, need at least ${MIN_FREE_SPACE_MB}MB."
        send_email_alert "Backup Failure: Disk Full" \
            "Backup aborted on $(hostname). Free space: ${available_mb}MB."
        exit 4
    fi

    log_message "INFO" "Disk space OK: ${available_mb}MB available."
}

create_backup() {
    local folder_name
    folder_name=$(basename "$SOURCE_DIR")
    BACKUP_NAME="${folder_name}_backup_${TIMESTAMP}.tar.gz"
    local backup_path="${BACKUP_DIR}/${BACKUP_NAME}"

    log_message "INFO" "Starting backup of '$SOURCE_DIR' -> '$backup_path'"

    tar -czf "$backup_path" -C "$(dirname "$SOURCE_DIR")" "$folder_name"

    if [[ -s "$backup_path" ]]; then
        local size
        size=$(du -h "$backup_path" | cut -f1)
        log_message "SUCCESS" "Backup created successfully: $backup_path (Size: $size)"
    else
        log_message "ERROR" "Backup file is empty or missing: $backup_path"
        exit 5
    fi
}

cleanup_old_backups() {
    log_message "INFO" "Cleaning up backups older than $RETENTION_DAYS days..."

    local deleted_count
    deleted_count=$(find "$BACKUP_DIR" -type f -name "*.tar.gz" -mtime +"$RETENTION_DAYS" -print -delete | wc -l)

    if [[ "$deleted_count" -gt 0 ]]; then
        log_message "INFO" "Deleted $deleted_count old backup(s)."
    else
        log_message "INFO" "No old backups to delete."
    fi
}

main() {
    log_message "INFO" "========== Backup script started =========="

    validate_input
    prepare_backup_dir
    check_disk_space
    create_backup
    cleanup_old_backups

    log_message "SUCCESS" "========== Backup script finished successfully =========="
}

main "$@"