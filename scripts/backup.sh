#!/bin/bash

# Pterodactyl Backup Script
BACKUP_DIR="/backup/pterodactyl"
DATE=$(date +%Y%m%d_%H%M%S)
PANEL_PATH="/var/www/pterodactyl"
DB_NAME="panel"
DB_USER="pterodactyl"
DB_PASS=$(grep DB_PASSWORD ${PANEL_PATH}/.env | cut -d '=' -f2)

# Create backup directory
mkdir -p ${BACKUP_DIR}/{database,files}

# Backup database
echo "Backing up database..."
mysqldump -u ${DB_USER} -p${DB_PASS} ${DB_NAME} | gzip > ${BACKUP_DIR}/database/${DB_NAME}_${DATE}.sql.gz

# Backup panel files
echo "Backing up panel files..."
tar -czf ${BACKUP_DIR}/files/panel_${DATE}.tar.gz -C ${PANEL_PATH} .

# Backup .env file
cp ${PANEL_PATH}/.env ${BACKUP_DIR}/files/env_${DATE}.backup

# Remove backups older than 7 days
find ${BACKUP_DIR}/database -type f -mtime +7 -delete
find ${BACKUP_DIR}/files -type f -mtime +7 -delete

echo "Backup completed: ${DATE}"