#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

sudo apt-get update -y
sudo apt-get install -y nginx stress-ng

sudo cp $SCRIPT_DIR/index.html /var/www/html/index.html

sudo bash -c 'cat > /etc/nginx/sites-available/default <<EOF
server {
    listen 80 default_server;
    root /var/www/html;
    index index.html;
    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF'

sudo systemctl enable nginx
sudo systemctl restart nginx

chmod +x $SCRIPT_DIR/gcp_deploy.sh
chmod +x $SCRIPT_DIR/monitor.sh

sudo touch /var/log/vcc_monitor.log
sudo chmod 666 /var/log/vcc_monitor.log

SUDOERS_LINE="vcc ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/nginx/sites-available/default, /bin/systemctl reload nginx, /bin/systemctl restart nginx"
echo "$SUDOERS_LINE" | sudo tee /etc/sudoers.d/vcc-nginx > /dev/null
sudo chmod 440 /etc/sudoers.d/vcc-nginx

echo "setup done"
echo "run: bash $SCRIPT_DIR/monitor.sh"
