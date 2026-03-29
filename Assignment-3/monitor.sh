#!/bin/bash

THRESHOLD=75
ZONE="asia-south1-a"
GCLOUD="/home/vcc/google-cloud-sdk/bin/gcloud"
INSTANCE_NAME="vcc-cloudvm"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
STATE_FILE="/var/tmp/gcp_active"
NGINX_CONF="/etc/nginx/sites-available/default"
BELOW_COUNT=0

get_cpu() {
    read CPU_LINE < /proc/stat
    set -- $CPU_LINE
    TOTAL1=$((${2}+${3}+${4}+${5}+${6}+${7}+${8}))
    IDLE1=${5}
    sleep 1
    read CPU_LINE < /proc/stat
    set -- $CPU_LINE
    TOTAL2=$((${2}+${3}+${4}+${5}+${6}+${7}+${8}))
    IDLE2=${5}
    DIFF_TOTAL=$((TOTAL2-TOTAL1))
    DIFF_IDLE=$((IDLE2-IDLE1))
    echo $(( (DIFF_TOTAL - DIFF_IDLE) * 100 / DIFF_TOTAL ))
}

get_mem() {
    free | awk '/Mem:/ {printf "%d", $3/$2*100}'
}

set_nginx_proxy() {
    GCP_IP=$1
    printf 'server {\n    listen 80 default_server;\n    location / {\n        proxy_pass http://%s;\n    }\n}\n' "$GCP_IP" | sudo tee $NGINX_CONF > /dev/null
    sudo systemctl reload nginx
}

set_nginx_local() {
    printf 'server {\n    listen 80 default_server;\n    root /var/www/html;\n    index index.html;\n    location / {\n        try_files $uri $uri/ =404;\n    }\n}\n' | sudo tee $NGINX_CONF > /dev/null
    sudo systemctl restart nginx
}

echo "$(date): monitoring started threshold=$THRESHOLD%"

while true; do
    CPU=$(get_cpu)
    MEM=$(get_mem)

    echo "$(date): cpu=$CPU% mem=$MEM% threshold=$THRESHOLD%"

    if [ $CPU -gt $THRESHOLD ] || [ $MEM -gt $THRESHOLD ]; then
        BELOW_COUNT=0
        if [ ! -f $STATE_FILE ]; then
            echo "$(date): threshold exceeded cpu=$CPU% mem=$MEM%"
            echo "$(date): deploying gcp vm instance=$INSTANCE_NAME zone=$ZONE"
            GCP_IP=$(bash $SCRIPT_DIR/gcp_deploy.sh)
            if [ -z "$GCP_IP" ]; then
                echo "$(date): gcp deploy failed ip was empty skipping nginx update"
                rm -f $STATE_FILE
            else
                echo $GCP_IP > $STATE_FILE
                echo "$(date): gcp vm is up at $GCP_IP"
                echo "$(date): updating nginx to proxy traffic to $GCP_IP"
                set_nginx_proxy $GCP_IP
                echo "$(date): nginx reloaded traffic now going to gcp"
            fi
        else
            echo "$(date): load still high but gcp vm already running, skipping deploy"
        fi
    else
        if [ -f $STATE_FILE ]; then
            BELOW_COUNT=$((BELOW_COUNT+1))
            echo "$(date): load back to normal cooldown $BELOW_COUNT/2 before scale down"
            if [ $BELOW_COUNT -ge 2 ]; then
                echo "$(date): starting scale down deleting gcp vm"
                $GCLOUD compute instances delete $INSTANCE_NAME --zone=$ZONE --quiet 2>/dev/null
                echo "$(date): gcp vm deleted restoring local nginx"
                rm -f $STATE_FILE
                set_nginx_local
                echo "$(date): local nginx restored serving traffic locally"
                BELOW_COUNT=0
            fi
        fi
    fi

    sleep 30
done
