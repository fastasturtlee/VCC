#!/bin/bash

PROJECT_ID="genial-analyzer-488811-k1"
REGION="asia-south1"
ZONE="asia-south1-a"

cd ~

echo "downloading gcloud sdk"
curl -O https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-linux-arm.tar.gz

echo "extracting"
tar -xf google-cloud-cli-linux-arm.tar.gz

echo "running installer"
./google-cloud-sdk/install.sh --quiet

source ~/.bashrc

echo "initializing gcloud"
./google-cloud-sdk/bin/gcloud init

./google-cloud-sdk/bin/gcloud config set project $PROJECT_ID
./google-cloud-sdk/bin/gcloud config set compute/zone $ZONE
./google-cloud-sdk/bin/gcloud config set compute/region $REGION

echo "enabling compute api"
./google-cloud-sdk/bin/gcloud services enable compute.googleapis.com

echo "done"
