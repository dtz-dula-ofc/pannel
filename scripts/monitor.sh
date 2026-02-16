#!/bin/bash

# Pterodactyl Monitoring Script
PANEL_PATH="/var/www/pterodactyl"
LOG_FILE="/var/log/pterodactyl-monitor.log"
ALERT_EMAIL="admin@yourdomain.com"

check_service() {
    if systemctl is-active --quiet $1; then
        echo "$1: RUNNING"
    else
        echo "$1: STOPPED"
        systemctl restart $1
        echo "$(date): Restarted $1" >> ${LOG_FILE}
        
        # Send alert
        echo "$1 was restarted at $(date)" | mail -s "Service Alert" ${ALERT_EMAIL}
    fi
}

check_disk_space() {
    USAGE=$(df -h / | awk 'NR==2 {print $5}' | sed 's/%//')
    if [ $USAGE -gt 85 ]; then
        echo "WARNING: Disk usage is at ${USAGE}%"
        echo "$(date): Disk usage critical: ${USAGE}%" >> ${LOG_FILE}
    else
        echo "Disk usage: ${USAGE}%"
    fi
}

check_queue_size() {
    QUEUE_SIZE=$(redis-cli llen queues:default)
    if [ $QUEUE_SIZE -gt 100 ]; then
        echo "WARNING: Queue size is ${QUEUE_SIZE}"
        echo "$(date): Large queue detected: ${QUEUE_SIZE}" >> ${LOG_FILE}
    else
        echo "Queue size: ${QUEUE_SIZE}"
    fi
}

check_php_fpm() {
    if curl -s http://localhost/status | grep -q "pool"; then
        echo "PHP-FPM: HEALTHY"
    else
        echo "PHP-FPM: UNHEALTHY"
        systemctl restart php8.1-fpm
    fi
}

echo "=== Pterodactyl Monitor $(date) ==="
check_service nginx
check_service php8.1-fpm
check_service mariadb
check_service redis-server
check_service pteroq
check_disk_space
check_queue_size
check_php_fpm