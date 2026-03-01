#!/usr/bin/env bash

set -euo pipefail

PROJECT_ID="genial-analyzer-488811-k1"
REGION="asia-south1"
ZONE="asia-south1-a"
NETWORK="default"

# Instance Template / VM
TEMPLATE_NAME="vcc-instance-template"
MACHINE_TYPE="e2-micro"
IMAGE_FAMILY="debian-12"
IMAGE_PROJECT="debian-cloud"
NETWORK_TAG="vcc-server"
STARTUP_SCRIPT='#!/bin/bash
apt-get update -y
apt-get install -y apache2
systemctl enable apache2
systemctl start apache2
echo "<h1>Instance $(hostname) running...</h1>" > /var/www/html/index.html'

# Managed Instance Group & Autoscaler
MIG_NAME="vcc-mig"
MIG_SIZE_INITIAL=1
AUTOSCALER_NAME="vcc-autoscaler"
MIN_INSTANCES=1
MAX_INSTANCES=2
CPU_TARGET=0.20          
COOL_DOWN_PERIOD=60s

# IAM
SA_NAME="vcc-restricted-sa"
SA_DISPLAY_NAME="VCC Restricted Service Account"
SA_ROLE="roles/compute.viewer"

# Firewall Rules
FW_DENY_ALL="vcc-deny-all-ingress"
FW_ALLOW_HTTP="vcc-allow-http"
FW_ALLOW_SSH="vcc-allow-ssh-admin"
ADMIN_IP="103.216.71.79"

# Derived values
SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

step() { echo; echo "==> [$1/$TOTAL_STEPS] $2"; }
TOTAL_STEPS=6

teardown() {
  echo "==> [TEARDOWN] Deleting all VCC resources..."

  echo "    Deleting autoscaler (if exists)..."
  gcloud compute instance-groups managed set-autoscaling "${MIG_NAME}" \
    --zone="${ZONE}" --mode=off --quiet 2>/dev/null || true

  echo "    Deleting Managed Instance Group..."
  gcloud compute instance-groups managed delete "${MIG_NAME}" \
    --zone="${ZONE}" --quiet 2>/dev/null || echo "    MIG not found, skipping."

  echo "    Deleting instance template..."
  gcloud compute instance-templates delete "${TEMPLATE_NAME}" \
    --quiet 2>/dev/null || echo "    Template not found, skipping."

  echo "    Deleting firewall rules..."
  for rule in "${FW_ALLOW_HTTP}" "${FW_ALLOW_SSH}" "${FW_DENY_ALL}"; do
    gcloud compute firewall-rules delete "${rule}" --quiet 2>/dev/null \
      || echo "    Rule ${rule} not found, skipping."
  done

  echo "    Removing IAM binding..."
  gcloud projects remove-iam-policy-binding "${PROJECT_ID}" \
    --member="serviceAccount:${SA_EMAIL}" \
    --role="${SA_ROLE}" --quiet 2>/dev/null || true

  echo "    Deleting service account..."
  gcloud iam service-accounts delete "${SA_EMAIL}" \
    --quiet 2>/dev/null || echo "    Service account not found, skipping."

  echo
  echo "==> Teardown complete."
}

if [[ "${1:-}" == "--teardown" ]]; then
  gcloud config set project "${PROJECT_ID}"
  teardown
  exit 0
fi

step 1 "Configuring gcloud project and defaults..."
gcloud config set project "${PROJECT_ID}"
gcloud config set compute/zone "${ZONE}"
gcloud config set compute/region "${REGION}"

# IAM — service account with restricted access

step 2 "Creating IAM service account with least-privilege role..."

if ! gcloud iam service-accounts describe "${SA_EMAIL}" --quiet 2>/dev/null; then
  gcloud iam service-accounts create "${SA_NAME}" \
    --display-name="${SA_DISPLAY_NAME}" \
    --project="${PROJECT_ID}"
  echo "    Created service account: ${SA_EMAIL}"
else
  echo "    Service account already exists, skipping creation."
fi

# Bind compute.viewer (read-only)
gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role="${SA_ROLE}" \
  --condition=None
echo "    Bound role '${SA_ROLE}' to ${SA_EMAIL}"

# Firewall Rules
step 3 "Configuring firewall rules..."

# Deny-all ingress
gcloud compute firewall-rules create "${FW_DENY_ALL}" \
  --network="${NETWORK}" \
  --direction=INGRESS \
  --action=DENY \
  --rules=all \
  --priority=65534 \
  --description="Default deny-all ingress fallback" \
  --quiet 2>/dev/null || echo "    ${FW_DENY_ALL}: already exists."

# Allow HTTP on port 80 to tagged instances
gcloud compute firewall-rules create "${FW_ALLOW_HTTP}" \
  --network="${NETWORK}" \
  --direction=INGRESS \
  --action=ALLOW \
  --rules=tcp:80 \
  --target-tags="${NETWORK_TAG}" \
  --priority=1000 \
  --description="Allow HTTP traffic to VCC servers" \
  --quiet 2>/dev/null || echo "    ${FW_ALLOW_HTTP}: already exists."

# Allow SSH on port 22 from admin IP only
gcloud compute firewall-rules create "${FW_ALLOW_SSH}" \
  --network="${NETWORK}" \
  --direction=INGRESS \
  --action=ALLOW \
  --rules=tcp:22 \
  --source-ranges="${ADMIN_IP}" \
  --target-tags="${NETWORK_TAG}" \
  --priority=1000 \
  --description="Allow SSH from admin IP only" \
  --quiet 2>/dev/null || echo "    ${FW_ALLOW_SSH}: already exists."

echo "Firewall rules applied."

# Instance Template
step 4 "Creating instance template: ${TEMPLATE_NAME}..."

gcloud compute instance-templates create "${TEMPLATE_NAME}" \
  --machine-type="${MACHINE_TYPE}" \
  --image-family="${IMAGE_FAMILY}" \
  --image-project="${IMAGE_PROJECT}" \
  --tags="${NETWORK_TAG}" \
  --service-account="${SA_EMAIL}" \
  --scopes="https://www.googleapis.com/auth/cloud-platform" \
  --metadata=startup-script="${STARTUP_SCRIPT}" \
  2>/dev/null || echo "    Template already exists."

echo "Instance template '${TEMPLATE_NAME}' ready."

# Managed Instance Group
step 5 "Creating Managed Instance Group: ${MIG_NAME}..."

gcloud compute instance-groups managed create "${MIG_NAME}" \
  --template="${TEMPLATE_NAME}" \
  --size="${MIG_SIZE_INITIAL}" \
  --zone="${ZONE}" \
  2>/dev/null || echo "    MIG already exists."

echo "    Waiting for MIG to reach stable state..."
gcloud compute instance-groups managed wait-until "${MIG_NAME}" \
  --stable \
  --zone="${ZONE}" \
  --timeout=300 2>/dev/null || true

# Additional robust wait loop with status verification
echo "Verifying MIG stability..."
MAX_WAIT=180
ELAPSED=0
SLEEP_INTERVAL=10

while [[ $ELAPSED -lt $MAX_WAIT ]]; do
  STATUS=$(gcloud compute instance-groups managed describe "${MIG_NAME}" \
    --zone="${ZONE}" \
    --format="value(status.isStable)" 2>/dev/null || echo "false")
  
  if [[ "${STATUS}" == "True" ]]; then
    echo "MIG is stable and ready."
    sleep 5
    break
  fi
  
  echo "MIG not yet stable, waiting... (${ELAPSED}s/${MAX_WAIT}s)"
  sleep ${SLEEP_INTERVAL}
  ELAPSED=$((ELAPSED + SLEEP_INTERVAL))
done

# Autoscaler
step 6 "Attaching CPU-based autoscaler: ${AUTOSCALER_NAME}..."

gcloud compute instance-groups managed set-autoscaling "${MIG_NAME}" \
  --zone="${ZONE}" \
  --min-num-replicas="${MIN_INSTANCES}" \
  --max-num-replicas="${MAX_INSTANCES}" \
  --target-cpu-utilization="${CPU_TARGET}" \
  --cool-down-period="${COOL_DOWN_PERIOD}"