#!/bin/bash

PROJECT_ID="genial-analyzer-488811-k1"
ZONE="asia-south1-a"
INSTANCE_NAME="vcc-cloudvm"
MACHINE_TYPE="e2-micro"
IMAGE_FAMILY="debian-12"
IMAGE_PROJECT="debian-cloud"
TAG="vcc-web"
GCLOUD="/home/vcc/google-cloud-sdk/bin/gcloud"

STARTUP='#!/bin/bash
apt-get update -y
apt-get install -y nginx
echo "<html><head><title>Hello World</title></head><body><h1>Hello World from M25AI2004</h1></body></html>" > /var/www/html/index.html
systemctl enable nginx
systemctl start nginx'

echo "using gcloud at $GCLOUD" >&2

EXISTING=$($GCLOUD compute instances describe $INSTANCE_NAME --zone=$ZONE --format="value(status)" 2>/dev/null)

if [ -n "$EXISTING" ]; then
    echo "instance already exists status=$EXISTING deleting it first" >&2
    $GCLOUD compute instances delete $INSTANCE_NAME --zone=$ZONE --quiet 2>&1 >&2
fi

echo "creating instance" >&2
$GCLOUD compute instances create $INSTANCE_NAME \
  --project=$PROJECT_ID \
  --zone=$ZONE \
  --machine-type=$MACHINE_TYPE \
  --image-family=$IMAGE_FAMILY \
  --image-project=$IMAGE_PROJECT \
  --tags=$TAG \
  --metadata=startup-script="$STARTUP" \
  --quiet 2>&1 | tee /dev/stderr >/dev/null

echo "creating firewall rule" >&2
$GCLOUD compute firewall-rules create vcc-allow-http \
  --network=default \
  --direction=INGRESS \
  --action=ALLOW \
  --rules=tcp:80 \
  --target-tags=$TAG \
  --priority=1000 \
  --quiet 2>/dev/null

IP=""
WAIT=0
while [ -z "$IP" ] && [ $WAIT -lt 120 ]; do
    sleep 10
    WAIT=$((WAIT+10))
    echo "waiting for ip attempt $WAIT/120s" >&2
    IP=$($GCLOUD compute instances describe $INSTANCE_NAME \
      --zone=$ZONE \
      --format="value(networkInterfaces[0].accessConfigs[0].natIP)" 2>/dev/null)
done

echo "ip=$IP waiting for nginx to be ready" >&2
READY=0
WHTTP=0
while [ $READY -eq 0 ] && [ $WHTTP -lt 180 ]; do
    sleep 10
    WHTTP=$((WHTTP+10))
    HTTP=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 5 http://$IP 2>/dev/null)
    echo "http check $WHTTP/180s status=$HTTP" >&2
    if [ "$HTTP" = "200" ]; then
        READY=1
    fi
done

echo "final ip=$IP" >&2
echo $IP
