#!/bin/bash

# Pterodactyl Update Script
PANEL_PATH="/var/www/pterodactyl"
BACKUP_PATH="/backup/pterodactyl/update_prep"

set -e

# Create pre-update backup
echo "Creating pre-update backup..."
mkdir -p ${BACKUP_PATH}
cp ${PANEL_PATH}/.env ${BACKUP_PATH}/
php ${PANEL_PATH}/artisan p:maintenance:mode --enable

# Download latest version
echo "Downloading latest panel version..."
cd /tmp
curl -Lo panel.tar.gz https://github.com/pterodactyl/panel/releases/latest/download/panel.tar.gz
tar -xzvf panel.tar.gz

# Copy new files
echo "Updating files..."
cp -r /tmp/panel/* ${PANEL_PATH}/

# Restore .env
cp ${BACKUP_PATH}/.env ${PANEL_PATH}/

# Update permissions
chmod -R 755 ${PANEL_PATH}/storage ${PANEL_PATH}/bootstrap/cache
chown -R pterodactyl:pterodactyl ${PANEL_PATH}

# Run updates
cd ${PANEL_PATH}
COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader
php artisan view:clear
php artisan config:clear
php artisan migrate --force

# Disable maintenance mode
php artisan p:maintenance:mode --disable

echo "Update completed successfully!"