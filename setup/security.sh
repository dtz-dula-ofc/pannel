#!/bin/bash

# Pterodactyl Security Hardening Script
# Complete security configuration for Pterodactyl Panel

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Variables
PANEL_PATH="/var/www/pterodactyl"
PANEL_USER="pterodactyl"
PANEL_GROUP="pterodactyl"
LOG_FILE="/var/log/pterodactyl-security.log"
BACKUP_DIR="/root/security-backups"

# Create backup directory
mkdir -p "$BACKUP_DIR"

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

backup_config() {
    local file=$1
    if [[ -f "$file" ]]; then
        cp "$file" "${BACKUP_DIR}/$(basename ${file}).$(date +%Y%m%d_%H%M%S).backup"
    fi
}

secure_ssh() {
    print_status "Hardening SSH configuration..."
    
    backup_config "/etc/ssh/sshd_config"
    
    # SSH Hardening
    sed -i 's/#PermitRootLogin.*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config
    sed -i 's/#PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
    sed -i 's/#PubkeyAuthentication.*/PubkeyAuthentication yes/' /etc/ssh/sshd_config
    sed -i 's/#MaxAuthTries.*/MaxAuthTries 3/' /etc/ssh/sshd_config
    sed -i 's/#MaxSessions.*/MaxSessions 2/' /etc/ssh/sshd_config
    sed -i 's/#ClientAliveInterval.*/ClientAliveInterval 300/' /etc/ssh/sshd_config
    sed -i 's/#ClientAliveCountMax.*/ClientAliveCountMax 2/' /etc/ssh/sshd_config
    sed -i 's/#PermitEmptyPasswords.*/PermitEmptyPasswords no/' /etc/ssh/sshd_config
    
    # Restrict SSH to specific users if needed
    echo "AllowUsers ${PANEL_USER} root" >> /etc/ssh/sshd_config
    
    # Use only SSH protocol 2
    echo "Protocol 2" >> /etc/ssh/sshd_config
    
    # Strong Ciphers
    echo "Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes192-ctr,aes128-ctr" >> /etc/ssh/sshd_config
    echo "MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,hmac-sha2-512,hmac-sha2-256" >> /etc/ssh/sshd_config
    echo "KexAlgorithms curve25519-sha256@libssh.org,diffie-hellman-group-exchange-sha256" >> /etc/ssh/sshd_config
    
    # Restart SSH
    systemctl restart sshd
    
    print_status "SSH hardened successfully"
}

setup_firewall() {
    print_status "Configuring advanced firewall rules..."
    
    # Reset UFW
    ufw --force reset
    
    # Default policies
    ufw default deny incoming
    ufw default allow outgoing
    
    # Allow essential services
    ufw allow 22/tcp comment 'SSH'
    ufw allow 80/tcp comment 'HTTP'
    ufw allow 443/tcp comment 'HTTPS'
    ufw allow 8080/tcp comment 'Wings'
    ufw allow 2022/tcp comment 'SFTP'
    
    # Rate limiting for SSH
    ufw limit 22/tcp
    
    # Allow specific IPs for admin access (optional)
    # read -p "Enter admin IP for SSH access (leave empty for all): " ADMIN_IP
    # if [[ -n "$ADMIN_IP" ]]; then
    #     ufw allow from ${ADMIN_IP} to any port 22
    # fi
    
    # Enable logging
    ufw logging on
    
    # Enable firewall
    echo "y" | ufw enable
    
    print_status "Firewall configured successfully"
}

configure_fail2ban() {
    print_status "Setting up Fail2ban with custom rules..."
    
    # Install fail2ban if not present
    apt install -y fail2ban
    
    # Backup original config
    backup_config "/etc/fail2ban/jail.conf"
    
    # Create custom configuration
    cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
# Ban IP for 1 hour
bantime = 3600
# Find failures within last 10 minutes
findtime = 600
# Allow 5 retries before ban
maxretry = 5
# Ignore local network
ignoreip = 127.0.0.1/8 ::1
# Ban action
banaction = ufw
# Email notifications
action = %(action_mwl)s

[sshd]
enabled = true
port = ssh
filter = sshd
logpath = /var/log/auth.log
maxretry = 3
bantime = 86400

[nginx-http-auth]
enabled = true
filter = nginx-http-auth
port = http,https
logpath = /var/log/nginx/error.log

[nginx-botsearch]
enabled = true
filter = nginx-botsearch
port = http,https
logpath = /var/log/nginx/access.log
maxretry = 2

[nginx-limit-req]
enabled = true
filter = nginx-limit-req
port = http,https
logpath = /var/log/nginx/error.log
maxretry = 5

[php-url-fopen]
enabled = true
filter = php-url-fopen
port = http,https
logpath = /var/log/nginx/access.log

[recidive]
enabled = true
filter = fail2ban-recidive
logpath = /var/log/fail2ban.log
maxretry = 3
bantime = 604800  ; 1 week
findtime = 86400   ; 1 day
EOF
    
    # Create custom filter for Pterodactyl
    cat > /etc/fail2ban/filter.d/pterodactyl.conf <<EOF
[Definition]
failregex = ^.*Failed login attempt.*email="<HOST>".*$
ignoreregex =
EOF
    
    # Add Pterodactyl jail
    cat >> /etc/fail2ban/jail.local <<EOF

[pterodactyl]
enabled = true
filter = pterodactyl
port = http,https
logpath = ${PANEL_PATH}/storage/logs/laravel-*.log
maxretry = 5
bantime = 3600
EOF
    
    # Restart fail2ban
    systemctl enable fail2ban
    systemctl restart fail2ban
    
    print_status "Fail2ban configured successfully"
}

secure_php() {
    print_status "Hardening PHP configuration..."
    
    PHP_INI="/etc/php/8.1/fpm/php.ini"
    backup_config "$PHP_INI"
    
    # PHP Security settings
    sed -i 's/disable_functions =.*/disable_functions = exec,passthru,shell_exec,system,proc_open,popen,curl_exec,curl_multi_exec,parse_ini_file,show_source,pcntl_exec,mail,ini_restore,openlog,readlink,link,symlink,posix_uname,posix_getpwuid,posix_getgrgid,posix_getpid,posix_kill,posix_mkfifo,posix_setpgid,posix_setsid,posix_setuid,posix_setgid,posix_getgroups,posix_getlogin,posix_ttyname,posix_ctermid,posix_access,posix_getcwd/' "$PHP_INI"
    
    sed -i 's/allow_url_fopen =.*/allow_url_fopen = Off/' "$PHP_INI"
    sed -i 's/allow_url_include =.*/allow_url_include = Off/' "$PHP_INI"
    sed -i 's/display_errors =.*/display_errors = Off/' "$PHP_INI"
    sed -i 's/log_errors =.*/log_errors = On/' "$PHP_INI"
    sed -i 's/error_reporting =.*/error_reporting = E_ALL \& ~E_DEPRECATED \& ~E_STRICT/' "$PHP_INI"
    sed -i 's/;cgi.fix_pathinfo=.*/cgi.fix_pathinfo=0/' "$PHP_INI"
    sed -i 's/session.cookie_httponly =.*/session.cookie_httponly = 1/' "$PHP_INI"
    sed -i 's/session.cookie_secure =.*/session.cookie_secure = 1/' "$PHP_INI"
    sed -i 's/session.use_only_cookies =.*/session.use_only_cookies = 1/' "$PHP_INI"
    sed -i 's/session.use_strict_mode =.*/session.use_strict_mode = 1/' "$PHP_INI"
    
    # Restart PHP-FPM
    systemctl restart php8.1-fpm
    
    print_status "PHP hardened successfully"
}

secure_nginx() {
    print_status "Hardening Nginx configuration..."
    
    NGINX_CONF="/etc/nginx/nginx.conf"
    backup_config "$NGINX_CONF"
    
    # Add security headers to main config
    sed -i '/http {/a \    # Security headers\n    add_header X-Frame-Options "SAMEORIGIN" always;\n    add_header X-Content-Type-Options "nosniff" always;\n    add_header X-XSS-Protection "1; mode=block" always;\n    add_header Referrer-Policy "strict-origin-when-cross-origin" always;\n    add_header Permissions-Policy "geolocation=(),midi=(),sync-xhr=(),microphone=(),camera=(),magnetometer=(),gyroscope=(),fullscreen=(self),payment=()";\n    add_header Content-Security-Policy "default-src '\''self'\''; script-src '\''self'\'' '\''unsafe-inline'\''; style-src '\''self'\'' '\''unsafe-inline'\''; img-src '\''self'\'' data: https:; font-src '\''self'\''; connect-src '\''self'\''; frame-ancestors '\''self'\''; base-uri '\''self'\''; form-action '\''self'\'';" always;\n' "$NGINX_CONF"
    
    # Hide Nginx version
    sed -i 's/# server_tokens off;/server_tokens off;/' "$NGINX_CONF"
    
    # Limit request methods
    sed -i '/http {/a \    # Limit request methods\n    if ($request_method !~ ^(GET|HEAD|POST)$) {\n        return 405;\n    }' "$NGINX_CONF"
    
    # Test and reload
    nginx -t && systemctl reload nginx
    
    print_status "Nginx hardened successfully"
}

secure_mysql() {
    print_status "Hardening MySQL/MariaDB configuration..."
    
    MYSQL_CONF="/etc/mysql/mariadb.conf.d/50-server.cnf"
    backup_config "$MYSQL_CONF"
    
    # Add security settings
    cat >> "$MYSQL_CONF" <<EOF

# Security Settings
[mysqld]
# Disable remote root login
skip-networking
# Only allow connections from localhost
bind-address = 127.0.0.1
# Disable local infile
local-infile = 0
# Symbolic links
symbolic-links = 0
# SSL/TLS
ssl-ca = /etc/mysql/ssl/ca-cert.pem
ssl-cert = /etc/mysql/ssl/server-cert.pem
ssl-key = /etc/mysql/ssl/server-key.pem
# Secure authentication
default-authentication-plugin = mysql_native_password
# Logging
log-error = /var/log/mysql/error.log
slow-query-log = 1
slow-query-log-file = /var/log/mysql/slow-queries.log
long-query-time = 2
EOF
    
    # Create SSL directory
    mkdir -p /etc/mysql/ssl
    
    # Restart MySQL
    systemctl restart mariadb
    
    # Run mysql_secure_installation automatically
    mysql -e "DELETE FROM mysql.user WHERE User='';"
    mysql -e "DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost', '127.0.0.1', '::1');"
    mysql -e "DROP DATABASE IF EXISTS test;"
    mysql -e "DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';"
    mysql -e "FLUSH PRIVILEGES;"
    
    print_status "MySQL/MariaDB hardened successfully"
}

install_security_tools() {
    print_status "Installing additional security tools..."
    
    # Install security packages
    apt install -y \
        rkhunter \
        chkrootkit \
        lynis \
        aide \
        clamav \
        clamav-daemon \
        unattended-upgrades \
        apt-listchanges \
        auditd \
        aide-common \
        debsums \
        tripwire \
        psad \
        snort
    
    # Configure automatic security updates
    cat > /etc/apt/apt.conf.d/50unattended-upgrades <<EOF
Unattended-Upgrade::Allowed-Origins {
    "\${distro_id}:\${distro_codename}";
    "\${distro_id}:\${distro_codename}-security";
    "\${distro_id}ESMApps:\${distro_codename}-apps-security";
    "\${distro_id}ESM:\${distro_codename}-infra-security";
};
Unattended-Upgrade::Package-Blacklist {
};
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Automatic-Reboot-Time "03:00";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Automatic-Cleanup "true";
EOF
    
    echo 'APT::Periodic::Update-Package-Lists "1";' > /etc/apt/apt.conf.d/20auto-upgrades
    echo 'APT::Periodic::Download-Upgradeable-Packages "1";' >> /etc/apt/apt.conf.d/20auto-upgrades
    echo 'APT::Periodic::AutocleanInterval "7";' >> /etc/apt/apt.conf.d/20auto-upgrades
    echo 'APT::Periodic::Unattended-Upgrade "1";' >> /etc/apt/apt.conf.d/20auto-upgrades
    
    print_status "Security tools installed"
}

configure_file_permissions() {
    print_status "Setting secure file permissions..."
    
    # Pterodactyl directory permissions
    chown -R ${PANEL_USER}:${PANEL_GROUP} ${PANEL_PATH}
    chmod -R 755 ${PANEL_PATH}
    chmod -R 770 ${PANEL_PATH}/storage
    chmod -R 770 ${PANEL_PATH}/bootstrap/cache
    
    # Set sensitive files to 600
    find ${PANEL_PATH} -name ".env" -exec chmod 600 {} \;
    find ${PANEL_PATH} -name "*.key" -exec chmod 600 {} \;
    
    # Restrict access to configuration directories
    chmod 750 ${PANEL_PATH}/config
    
    # SSH directory permissions
    chmod 700 /root/.ssh
    chmod 600 /root/.ssh/authorized_keys
    
    # Log directories
    chmod 750 /var/log/nginx
    chmod 640 /var/log/nginx/*.log
    
    print_status "File permissions configured"
}

setup_kernel_hardening() {
    print_status "Applying kernel hardening..."
    
    backup_config "/etc/sysctl.conf"
    
    cat >> /etc/sysctl.conf <<EOF

# Kernel hardening
# IP Spoofing protection
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1

# Ignore ICMP redirects
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0

# Ignore send redirects
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0

# Disable source packet routing
net.ipv4.conf.all.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0

# Block SYN attacks
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_max_syn_backlog = 2048
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_syn_retries = 5

# Ignore ICMP ping requests
net.ipv4.icmp_echo_ignore_all = 1

# Ignore Directed pings
net.ipv4.icmp_echo_ignore_broadcasts = 1

# Ignore ICMP redirects
net.ipv4.conf.all.secure_redirects = 0

# Log Martians
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1

# Disable IPv6 if not needed
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
EOF
    
    sysctl -p
    
    print_status "Kernel hardening applied"
}

setup_modsecurity() {
    print_status "Installing and configuring ModSecurity..."
    
    apt install -y libmodsecurity3 libnginx-mod-security
    
    # Create ModSecurity directory
    mkdir -p /etc/nginx/modsec
    cd /etc/nginx/modsec
    
    # Download OWASP CRS
    git clone https://github.com/coreruleset/coreruleset.git
    mv coreruleset/crs-setup.conf.example crs-setup.conf
    mv coreruleset/rules/ .
    
    # Create main config
    cat > /etc/nginx/modsec/modsecurity.conf <<EOF
# Include the base rules
Include /etc/nginx/modsec/coreruleset/crs-setup.conf
Include /etc/nginx/modsec/coreruleset/rules/*.conf

# SecRuleEngine On
SecRuleEngine DetectionOnly
SecRequestBodyAccess On
SecResponseBodyAccess On
SecResponseBodyMimeType text/plain text/html text/xml application/json
SecDefaultAction "phase:1,log,auditlog,pass"
SecDefaultAction "phase:2,log,auditlog,pass"
EOF
    
    # Enable ModSecurity in Nginx
    cat >> /etc/nginx/nginx.conf <<EOF

# ModSecurity
load_module modules/ngx_http_modsecurity_module.so;
EOF
    
    print_status "ModSecurity configured"
}

setup_apparmor() {
    print_status "Configuring AppArmor..."
    
    apt install -y apparmor apparmor-utils
    
    # Enable AppArmor
    systemctl enable apparmor
    systemctl start apparmor
    
    # Create custom profile for Pterodactyl
    cat > /etc/apparmor.d/usr.bin.php-fpm8.1 <<EOF
#include <tunables/global>

/usr/sbin/php-fpm8.1 {
    #include <abstractions/base>
    #include <abstractions/php>
    #include <abstractions/nameservice>
    
    ${PANEL_PATH}/ r,
    ${PANEL_PATH}/** rwk,
    /tmp/pterodactyl-* rwk,
    /var/log/php8.1-fpm.log rw,
    /var/run/php/php8.1-fpm.pid rwk,
    
    # Deny access to system files
    deny /etc/shadow r,
    deny /etc/security/** r,
}
EOF
    
    apparmor_parser -r /etc/apparmor.d/usr.bin.php-fpm8.1
    
    print_status "AppArmor configured"
}

configure_auditing() {
    print_status "Setting up system auditing..."
    
    # Install auditd
    apt install -y auditd audispd-plugins
    
    # Configure audit rules
    cat > /etc/audit/rules.d/audit.rules <<EOF
# Remove any existing rules
-D

# Buffer size
-b 8192

# Failure mode
-f 1

# Monitor time changes
-w /etc/localtime -p wa -k time-change

# Monitor user/group database
-w /etc/group -p wa -k identity
-w /etc/passwd -p wa -k identity
-w /etc/gshadow -p wa -k identity
-w /etc/shadow -p wa -k identity

# Monitor network environment
-w /etc/hosts -p wa -k system-locale
-w /etc/network/ -p wa -k system-locale

# Monitor login/logout events
-w /var/log/faillog -p wa -k logins
-w /var/log/lastlog -p wa -k logins
-w /var/run/faillock/ -p wa -k logins

# Monitor session initiation
-w /var/run/utmp -p wa -k session
-w /var/log/wtmp -p wa -k session
-w /var/log/btmp -p wa -k session

# Monitor Pterodactyl files
-w ${PANEL_PATH}/.env -p wa -k pterodactyl-config
-w ${PANEL_PATH}/storage/logs/ -p wa -k pterodactyl-logs

# Monitor SSH configuration
-w /etc/ssh/sshd_config -p wa -k sshd

# Monitor sudoers
-w /etc/sudoers -p wa -k sudoers
-w /etc/sudoers.d/ -p wa -k sudoers

# Make the configuration immutable
-e 2
EOF
    
    # Restart auditd
    service auditd restart
    
    print_status "System auditing configured"
}

display_summary() {
    echo ""
    echo "================================="
    echo "Security Hardening Complete!"
    echo "================================="
    echo ""
    echo "Applied security measures:"
    echo "✓ SSH Hardening"
    echo "✓ Firewall Configuration"
    echo "✓ Fail2ban Setup"
    echo "✓ PHP Hardening"
    echo "✓ Nginx Hardening"
    echo "✓ MySQL Hardening"
    echo "✓ Security Tools Installed"
    echo "✓ File Permission Hardening"
    echo "✓ Kernel Hardening"
    echo "✓ ModSecurity Setup"
    echo "✓ AppArmor Configuration"
    echo "✓ System Auditing"
    echo ""
    echo "Log file: ${LOG_FILE}"
    echo "Backups: ${BACKUP_DIR}"
    echo ""
    echo "Next steps:"
    echo "1. Review logs in /var/log/"
    echo "2. Run lynis audit: lynis audit system"
    echo "3. Configure regular security scans"
    echo "4. Set up offsite backups"
    echo ""
    print_warning "Please reboot the system to apply all changes"
    echo "================================="
}

# Main menu
display_menu() {
    echo ""
    echo "================================="
    echo "Pterodactyl Security Menu"
    echo "================================="
    echo "1) Secure SSH"
    echo "2) Configure Firewall"
    echo "3) Setup Fail2ban"
    echo "4) Harden PHP"
    echo "5) Harden Nginx"
    echo "6) Harden MySQL"
    echo "7) Install Security Tools"
    echo "8) Set File Permissions"
    echo "9) Apply Kernel Hardening"
    echo "10) Setup ModSecurity"
    echo "11) Configure AppArmor"
    echo "12) Setup System Auditing"
    echo "13) Run All Security Measures"
    echo "14) Exit"
    echo ""
    read -p "Select option [1-14]: " MENU_CHOICE
}

# Main execution
main() {
    check_root
    
    while true; do
        display_menu
        
        case $MENU_CHOICE in
            1) secure_ssh ;;
            2) setup_firewall ;;
            3) configure_fail2ban ;;
            4) secure_php ;;
            5) secure_nginx ;;
            6) secure_mysql ;;
            7) install_security_tools ;;
            8) configure_file_permissions ;;
            9) setup_kernel_hardening ;;
            10) setup_modsecurity ;;
            11) setup_apparmor ;;
            12) configure_auditing ;;
            13)
                secure_ssh
                setup_firewall
                configure_fail2ban
                secure_php
                secure_nginx
                secure_mysql
                install_security_tools
                configure_file_permissions
                setup_kernel_hardening
                setup_modsecurity
                setup_apparmor
                configure_auditing
                display_summary
                exit 0
                ;;
            14) 
                print_status "Exiting security configuration"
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