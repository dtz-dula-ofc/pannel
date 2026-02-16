#!/bin/bash

# Pterodactyl Panel Installation Script
# For Ubuntu 20.04/22.04 LTS

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration Variables
PANEL_USER="pterodactyl"
PANEL_GROUP="pterodactyl"
PANEL_PATH="/var/www/pterodactyl"
DB_NAME="panel"
DB_USER="pterodactyl"
DB_PASS=$(openssl rand -base64 32)
PANEL_DOMAIN=""
ADMIN_EMAIL=""
ADMIN_USER=""
ADMIN_PASS=""

# Logging
LOG_FILE="/var/log/pterodactyl-install.log"
exec > >(tee -a "$LOG_FILE") 2>&1

# Functions
print_status() {
    echo -e "${GREEN}[*]${NC} $1"
}

print_error() {
    echo -e "${RED}[!]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[!]${NC} $1"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root"
        exit 1
    fi
}

get_user_input() {
    echo "================================="
    echo "Pterodactyl Panel Installation"
    echo "================================="
    echo ""
    
    read -p "Enter your domain (e.g., panel.example.com): " PANEL_DOMAIN
    read -p "Enter admin email: " ADMIN_EMAIL
    read -p "Enter admin username: " ADMIN_USER
    read -s -p "Enter admin password: " ADMIN_PASS
    echo ""
    read -s -p "Confirm admin password: " ADMIN_PASS_CONFIRM
    echo ""
    
    if [[ "$ADMIN_PASS" != "$ADMIN_PASS_CONFIRM" ]]; then
        print_error "Passwords do not match!"
        exit 1
    fi
}

install_dependencies() {
    print_status "Updating system packages..."
    apt update && apt upgrade -y
    
    print_status "Installing required packages..."
    apt install -y software-properties-common curl wget git unzip \
        nginx mariadb-server mariadb-client redis-server \
        certbot python3-certbot-nginx fail2ban ufw \
        tar xz-utils gnupg openssl
        
    print_status "Adding PHP repository..."
    add-apt-repository ppa:ondrej/php -y
    apt update
    
    print_status "Installing PHP 8.1 and extensions..."
    apt install -y php8.1 php8.1-cli php8.1-common php8.1-gd \
        php8.1-mysql php8.1-pdo php8.1-mbstring php8.1-tokenizer \
        php8.1-bcmath php8.1-xml php8.1-fpm php8.1-curl php8.1-zip \
        php8.1-intl php8.1-bz2 php8.1-readline php8.1-soap
        
    print_status "Installing Composer..."
    curl -sS https://getcomposer.org/installer | php
    mv composer.phar /usr/local/bin/composer
    chmod +x /usr/local/bin/composer
}

configure_database() {
    print_status "Configuring MariaDB..."
    
    # Secure MariaDB installation
    mysql -e "ALTER USER 'root'@'localhost' IDENTIFIED BY '${DB_PASS}';"
    mysql -e "DELETE FROM mysql.user WHERE User='';"
    mysql -e "DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost', '127.0.0.1', '::1');"
    mysql -e "DROP DATABASE IF EXISTS test;"
    mysql -e "DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';"
    mysql -e "FLUSH PRIVILEGES;"
    
    # Create database and user
    mysql -u root -p"${DB_PASS}" <<EOF
CREATE DATABASE ${DB_NAME};
CREATE USER '${DB_USER}'@'127.0.0.1' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'127.0.0.1' WITH GRANT OPTION;
FLUSH PRIVILEGES;
EOF
    
    # Save database credentials
    cat > /root/.pterodactyl_db_credentials <<EOF
Database Credentials:
Host: 127.0.0.1
Port: 3306
Database: ${DB_NAME}
Username: ${DB_USER}
Password: ${DB_PASS}
EOF
    chmod 600 /root/.pterodactyl_db_credentials
}

install_panel() {
    print_status "Creating panel user..."
    useradd -r -s /bin/false ${PANEL_USER}
    mkdir -p ${PANEL_PATH}
    
    print_status "Downloading Pterodactyl Panel..."
    cd /tmp
    curl -Lo panel.tar.gz https://github.com/pterodactyl/panel/releases/latest/download/panel.tar.gz
    tar -xzvf panel.tar.gz -C ${PANEL_PATH}
    cd ${PANEL_PATH}
    
    print_status "Setting permissions..."
    cp .env.example .env
    chmod -R 755 storage/* bootstrap/cache/
    
    print_status "Installing PHP dependencies..."
    COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader
    
    print_status "Generating application key..."
    php artisan key:generate --force
    
    print_status "Configuring environment..."
    sed -i "s/DB_PASSWORD=.*/DB_PASSWORD=${DB_PASS}/g" .env
    sed -i "s/DB_USERNAME=.*/DB_USERNAME=${DB_USER}/g" .env
    sed -i "s/DB_DATABASE=.*/DB_DATABASE=${DB_NAME}/g" .env
    sed -i "s/APP_URL=.*/APP_URL=https:\/\/${PANEL_DOMAIN}/g" .env
    
    print_status "Running database migrations..."
    php artisan migrate --seed --force
    
    print_status "Creating admin user..."
    php artisan p:user:make --email="${ADMIN_EMAIL}" \
        --username="${ADMIN_USER}" \
        --password="${ADMIN_PASS}" \
        --name-first="Admin" \
        --name-last="User" \
        --admin=1
    
    print_status "Setting ownership..."
    chown -R ${PANEL_USER}:${PANEL_USER} ${PANEL_PATH}
    chown -R ${PANEL_USER}:${PANEL_USER} ${PANEL_PATH}/storage
    chown -R ${PANEL_USER}:${PANEL_USER} ${PANEL_PATH}/bootstrap/cache
}

configure_webserver() {
    print_status "Configuring Nginx..."
    
    # Copy Nginx configuration
    cp /root/pterodactyl-setup/config/nginx/pterodactyl.conf \
        /etc/nginx/sites-available/pterodactyl.conf
        
    # Replace domain placeholder
    sed -i "s/your_domain.com/${PANEL_DOMAIN}/g" \
        /etc/nginx/sites-available/pterodactyl.conf
    
    # Enable site
    ln -sf /etc/nginx/sites-available/pterodactyl.conf \
        /etc/nginx/sites-enabled/
    rm -f /etc/nginx/sites-enabled/default
    
    # Test and reload
    nginx -t && systemctl reload nginx
    
    print_status "Configuring PHP-FPM..."
    cp /root/pterodactyl-setup/config/php/www.conf /etc/php/8.1/fpm/pool.d/www.conf
    systemctl restart php8.1-fpm
}

configure_ssl() {
    print_status "Setting up SSL certificate..."
    
    if [[ -n "$PANEL_DOMAIN" ]]; then
        certbot --nginx -d ${PANEL_DOMAIN} --non-interactive \
            --agree-tos --email ${ADMIN_EMAIL} --redirect
    fi
}

configure_queue_worker() {
    print_status "Configuring queue worker..."
    
    # Setup cron
    echo "* * * * * php ${PANEL_PATH}/artisan schedule:run >> /dev/null 2>&1" | \
        crontab -u ${PANEL_USER} -
    
    # Copy systemd service
    cp /root/pterodactyl-setup/config/systemd/pteroq.service \
        /etc/systemd/system/
    
    # Enable and start
    systemctl daemon-reload
    systemctl enable pteroq.service
    systemctl start pteroq.service
}

configure_redis() {
    print_status "Configuring Redis..."
    systemctl enable redis-server
    systemctl start redis-server
    
    # Update .env for Redis
    cd ${PANEL_PATH}
    sed -i "s/REDIS_HOST=.*/REDIS_HOST=127.0.0.1/g" .env
    sed -i "s/REDIS_PASSWORD=.*/REDIS_PASSWORD=null/g" .env
    sed -i "s/REDIS_PORT=.*/REDIS_PORT=6379/g" .env
    
    sed -i "s/QUEUE_CONNECTION=.*/QUEUE_CONNECTION=redis/g" .env
    sed -i "s/SESSION_DRIVER=.*/SESSION_DRIVER=redis/g" .env
    sed -i "s/CACHE_DRIVER=.*/CACHE_DRIVER=redis/g" .env
}

configure_firewall() {
    print_status "Configuring firewall..."
    ufw default deny incoming
    ufw default allow outgoing
    ufw allow 22/tcp comment 'SSH'
    ufw allow 80/tcp comment 'HTTP'
    ufw allow 443/tcp comment 'HTTPS'
    ufw allow 8080/tcp comment 'Wings'
    ufw allow 2022/tcp comment 'SFTP'
    echo "y" | ufw enable
}

configure_fail2ban() {
    print_status "Configuring Fail2ban..."
    cp /root/pterodactyl-setup/config/fail2ban/jail.local /etc/fail2ban/
    systemctl enable fail2ban
    systemctl start fail2ban
}

display_summary() {
    echo ""
    echo "================================="
    echo "Installation Complete!"
    echo "================================="
    echo ""
    echo "Panel URL: https://${PANEL_DOMAIN}"
    echo "Admin Login: ${ADMIN_USER}"
    echo "Admin Password: [as configured]"
    echo ""
    echo "Database Credentials saved in: /root/.pterodactyl_db_credentials"
    echo "Installation Log: ${LOG_FILE}"
    echo ""
    echo "Next Steps:"
    echo "1. Configure Wings (Daemon) for your nodes"
    echo "2. Set up backups using /root/pterodactyl-setup/scripts/backup.sh"
    echo "3. Monitor panel using /root/pterodactyl-setup/scripts/monitor.sh"
    echo ""
    print_warning "Please save these credentials securely!"
    echo "================================="
}

# Main execution
main() {
    check_root
    get_user_input
    install_dependencies
    configure_database
    install_panel
    configure_webserver
    configure_ssl
    configure_redis
    configure_queue_worker
    configure_firewall
    configure_fail2ban
    display_summary
}

main