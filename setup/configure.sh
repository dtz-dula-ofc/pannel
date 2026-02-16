#!/bin/bash

# Pterodactyl Panel Configuration Script
# This script handles post-installation configuration

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Configuration variables
PANEL_PATH="/var/www/pterodactyl"
PANEL_USER="pterodactyl"
PANEL_GROUP="pterodactyl"
LOG_FILE="/var/log/pterodactyl-configure.log"

# Functions
print_status() {
    echo -e "${GREEN}[*]${NC} $1"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

print_error() {
    echo -e "${RED}[!]${NC} $1"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR: $1" >> "$LOG_FILE"
}

print_warning() {
    echo -e "${YELLOW}[!]${NC} $1"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] WARNING: $1" >> "$LOG_FILE"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root"
        exit 1
    fi
}

configure_environment() {
    print_status "Configuring environment variables..."
    
    cd "$PANEL_PATH"
    
    # Get user input
    read -p "Enter application URL (e.g., https://panel.example.com): " APP_URL
    read -p "Enter timezone (e.g., America/New_York): " APP_TIMEZONE
    read -p "Enter locale (e.g., en): " APP_LOCALE
    
    # Update .env file
    sed -i "s|APP_URL=.*|APP_URL=${APP_URL}|g" .env
    sed -i "s/APP_TIMEZONE=.*/APP_TIMEZONE=${APP_TIMEZONE}/g" .env
    sed -i "s/APP_LOCALE=.*/APP_LOCALE=${APP_LOCALE}/g" .env
    sed -i "s/APP_ENV=.*/APP_ENV=production/g" .env
    sed -i "s/APP_DEBUG=.*/APP_DEBUG=false/g" .env
    
    print_status "Environment configured successfully"
}

configure_mail() {
    print_status "Configuring mail settings..."
    
    echo ""
    echo "Select mail driver:"
    echo "1) SMTP"
    echo "2) Sendmail"
    echo "3) Mailgun"
    echo "4) SES"
    echo "5) Postmark"
    echo "6) Skip"
    read -p "Choose [1-6]: " MAIL_CHOICE
    
    case $MAIL_CHOICE in
        1)
            read -p "SMTP Host: " MAIL_HOST
            read -p "SMTP Port: " MAIL_PORT
            read -p "SMTP Username: " MAIL_USERNAME
            read -s -p "SMTP Password: " MAIL_PASSWORD
            echo ""
            read -p "Encryption (tls/ssl): " MAIL_ENCRYPTION
            read -p "From Address: " MAIL_FROM
            
            sed -i "s/MAIL_DRIVER=.*/MAIL_DRIVER=smtp/g" .env
            sed -i "s/MAIL_HOST=.*/MAIL_HOST=${MAIL_HOST}/g" .env
            sed -i "s/MAIL_PORT=.*/MAIL_PORT=${MAIL_PORT}/g" .env
            sed -i "s/MAIL_USERNAME=.*/MAIL_USERNAME=${MAIL_USERNAME}/g" .env
            sed -i "s/MAIL_PASSWORD=.*/MAIL_PASSWORD=${MAIL_PASSWORD}/g" .env
            sed -i "s/MAIL_ENCRYPTION=.*/MAIL_ENCRYPTION=${MAIL_ENCRYPTION}/g" .env
            sed -i "s/MAIL_FROM_ADDRESS=.*/MAIL_FROM_ADDRESS=${MAIL_FROM}/g" .env
            ;;
        2)
            sed -i "s/MAIL_DRIVER=.*/MAIL_DRIVER=sendmail/g" .env
            ;;
        3|4|5)
            print_warning "Please configure ${MAIL_CHOICE} manually in the .env file"
            ;;
        6)
            print_status "Skipping mail configuration"
            return
            ;;
    esac
    
    print_status "Mail configured successfully"
}

configure_cache() {
    print_status "Optimizing cache..."
    
    cd "$PANEL_PATH"
    
    # Clear existing cache
    php artisan optimize:clear
    
    # Cache configurations
    php artisan config:cache
    php artisan route:cache
    php artisan view:cache
    
    # Set permissions
    chown -R ${PANEL_USER}:${PANEL_GROUP} storage bootstrap/cache
    chmod -R 755 storage bootstrap/cache
    
    print_status "Cache optimized successfully"
}

configure_cron_jobs() {
    print_status "Setting up cron jobs..."
    
    # Backup cron
    read -p "Enter backup directory [/backup/pterodactyl]: " BACKUP_DIR
    BACKUP_DIR=${BACKUP_DIR:-/backup/pterodactyl}
    mkdir -p "$BACKUP_DIR"
    
    # Add cron jobs
    (crontab -l 2>/dev/null; echo "# Pterodactyl Panel Cron Jobs") | crontab -
    (crontab -l 2>/dev/null; echo "* * * * * php ${PANEL_PATH}/artisan schedule:run >> /dev/null 2>&1") | crontab -
    (crontab -l 2>/dev/null; echo "0 2 * * * /root/pterodactyl-setup/scripts/backup.sh >> ${BACKUP_DIR}/backup.log 2>&1") | crontab -
    (crontab -l 2>/dev/null; echo "*/5 * * * * /root/pterodactyl-setup/scripts/monitor.sh >> /var/log/pterodactyl-monitor.log 2>&1") | crontab -
    
    print_status "Cron jobs configured successfully"
}

configure_php_ini() {
    print_status "Optimizing PHP settings..."
    
    PHP_INI="/etc/php/8.1/fpm/php.ini"
    
    # Backup original
    cp "$PHP_INI" "${PHP_INI}.backup"
    
    # Optimize PHP settings
    sed -i 's/memory_limit = .*/memory_limit = 256M/' "$PHP_INI"
    sed -i 's/max_execution_time = .*/max_execution_time = 300/' "$PHP_INI"
    sed -i 's/max_input_time = .*/max_input_time = 300/' "$PHP_INI"
    sed -i 's/post_max_size = .*/post_max_size = 100M/' "$PHP_INI"
    sed -i 's/upload_max_filesize = .*/upload_max_filesize = 100M/' "$PHP_INI"
    sed -i 's/max_file_uploads = .*/max_file_uploads = 20/' "$PHP_INI"
    sed -i 's/;date.timezone =.*/date.timezone = UTC/' "$PHP_INI"
    
    # Security settings
    sed -i 's/display_errors = .*/display_errors = Off/' "$PHP_INI"
    sed -i 's/log_errors = .*/log_errors = On/' "$PHP_INI"
    sed -i 's/error_log = .*/error_log = \/var\/log\/php_errors.log/' "$PHP_INI"
    
    # Restart PHP-FPM
    systemctl restart php8.1-fpm
    
    print_status "PHP settings optimized"
}

configure_nginx_security() {
    print_status "Hardening Nginx configuration..."
    
    NGINX_CONF="/etc/nginx/nginx.conf"
    
    # Add security headers to all sites
    sed -i '/http {/a \    # Security headers\n    add_header X-Frame-Options "SAMEORIGIN" always;\n    add_header X-Content-Type-Options "nosniff" always;\n    add_header X-XSS-Protection "1; mode=block" always;\n    add_header Referrer-Policy "strict-origin-when-cross-origin" always;\n    add_header Permissions-Policy "geolocation=(),midi=(),sync-xhr=(),microphone=(),camera=(),magnetometer=(),gyroscope=(),fullscreen=(self),payment=()";' "$NGINX_CONF"
    
    # Hide Nginx version
    sed -i 's/# server_tokens off;/server_tokens off;/' "$NGINX_CONF"
    
    # Test configuration
    nginx -t && systemctl reload nginx
    
    print_status "Nginx security headers configured"
}

configure_database_optimization() {
    print_status "Optimizing MariaDB configuration..."
    
    MYSQL_CONF="/etc/mysql/mariadb.conf.d/50-server.cnf"
    
    # Backup original
    cp "$MYSQL_CONF" "${MYSQL_CONF}.backup"
    
    # Add performance optimizations
    cat >> "$MYSQL_CONF" <<EOF

# Pterodactyl Performance Optimizations
[mysqld]
innodb_buffer_pool_size = 256M
innodb_log_file_size = 64M
innodb_flush_method = O_DIRECT
innodb_flush_log_at_trx_commit = 2
max_connections = 150
query_cache_size = 0
query_cache_type = 0
thread_cache_size = 8
tmp_table_size = 32M
max_heap_table_size = 32M
EOF
    
    # Restart MariaDB
    systemctl restart mariadb
    
    print_status "MariaDB optimized"
}

configure_redis_cache() {
    print_status "Configuring Redis for caching..."
    
    REDIS_CONF="/etc/redis/redis.conf"
    
    # Backup original
    cp "$REDIS_CONF" "${REDIS_CONF}.backup"
    
    # Optimize Redis
    sed -i 's/# maxmemory <bytes>/maxmemory 256mb/' "$REDIS_CONF"
    sed -i 's/# maxmemory-policy noeviction/maxmemory-policy allkeys-lru/' "$REDIS_CONF"
    sed -i 's/appendonly no/appendonly yes/' "$REDIS_CONF"
    sed -i 's/appendfsync everysec/appendfsync always/' "$REDIS_CONF"
    
    # Restart Redis
    systemctl restart redis-server
    
    print_status "Redis configured for optimal caching"
}

configure_backup_rotation() {
    print_status "Setting up backup rotation..."
    
    cat > /etc/logrotate.d/pterodactyl <<EOF
${PANEL_PATH}/storage/logs/*.log {
    daily
    missingok
    rotate 14
    compress
    delaycompress
    notifempty
    create 0640 ${PANEL_USER} ${PANEL_GROUP}
    sharedscripts
    postrotate
        php ${PANEL_PATH}/artisan queue:restart
    endscript
}

/var/log/nginx/pterodactyl-*.log {
    daily
    missingok
    rotate 14
    compress
    delaycompress
    notifempty
    create 0640 www-data adm
    sharedscripts
    postrotate
        [ -f /var/run/nginx.pid ] && kill -USR1 \`cat /var/run/nginx.pid\`
    endscript
}

/backup/pterodactyl/*.log {
    weekly
    missingok
    rotate 4
    compress
    notifempty
}
EOF
    
    print_status "Backup rotation configured"
}

configure_performance_tuning() {
    print_status "Applying performance tuning..."
    
    # System limits
    cat >> /etc/security/limits.conf <<EOF
${PANEL_USER} soft nofile 65536
${PANEL_USER} hard nofile 65536
${PANEL_USER} soft nproc 4096
${PANEL_USER} hard nproc 4096
EOF
    
    # Kernel parameters
    cat >> /etc/sysctl.conf <<EOF
# Pterodactyl Performance
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.core.netdev_max_backlog = 65535
net.ipv4.tcp_fin_timeout = 30
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_tw_recycle = 0
net.ipv4.tcp_keepalive_time = 1200
net.ipv4.ip_local_port_range = 1024 65535
EOF
    
    sysctl -p
    
    print_status "Performance tuning applied"
}

configure_monitoring_alerts() {
    print_status "Configuring monitoring alerts..."
    
    read -p "Enter email for alerts: " ALERT_EMAIL
    
    # Create monitoring config
    cat > /etc/pterodactyl-monitor.conf <<EOF
# Monitoring Configuration
ALERT_EMAIL="${ALERT_EMAIL}"
PANEL_PATH="${PANEL_PATH}"
CHECK_INTERVAL=300
DISK_WARNING=80
DISK_CRITICAL=90
QUEUE_WARNING=50
QUEUE_CRITICAL=100
EOF
    
    # Setup monitoring service
    cat > /etc/systemd/system/pterodactyl-monitor.service <<EOF
[Unit]
Description=Pterodactyl Panel Monitor
After=network.target

[Service]
Type=simple
User=root
ExecStart=/root/pterodactyl-setup/scripts/monitor.sh
Restart=always
RestartSec=300

[Install]
WantedBy=multi-user.target
EOF
    
    systemctl daemon-reload
    systemctl enable pterodactyl-monitor.service
    systemctl start pterodactyl-monitor.service
    
    print_status "Monitoring alerts configured"
}

display_menu() {
    echo ""
    echo "================================="
    echo "Pterodactyl Configuration Menu"
    echo "================================="
    echo "1) Configure Environment"
    echo "2) Configure Mail Settings"
    echo "3) Optimize Cache"
    echo "4) Configure Cron Jobs"
    echo "5) Optimize PHP Settings"
    echo "6) Configure Nginx Security"
    echo "7) Optimize Database"
    echo "8) Configure Redis Cache"
    echo "9) Configure Backup Rotation"
    echo "10) Performance Tuning"
    echo "11) Configure Monitoring Alerts"
    echo "12) Run All Configurations"
    echo "13) Exit"
    echo ""
    read -p "Select option [1-13]: " MENU_CHOICE
}

# Main execution
main() {
    check_root
    
    while true; do
        display_menu
        
        case $MENU_CHOICE in
            1) configure_environment ;;
            2) configure_mail ;;
            3) configure_cache ;;
            4) configure_cron_jobs ;;
            5) configure_php_ini ;;
            6) configure_nginx_security ;;
            7) configure_database_optimization ;;
            8) configure_redis_cache ;;
            9) configure_backup_rotation ;;
            10) configure_performance_tuning ;;
            11) configure_monitoring_alerts ;;
            12)
                configure_environment
                configure_mail
                configure_cache
                configure_cron_jobs
                configure_php_ini
                configure_nginx_security
                configure_database_optimization
                configure_redis_cache
                configure_backup_rotation
                configure_performance_tuning
                configure_monitoring_alerts
                ;;
            13) 
                print_status "Exiting configuration"
                exit 0
                ;;
            *)
                print_error "Invalid option"
                ;;
        esac
        
        echo ""
        read -p "Press Enter to continue..."
    done
}

main