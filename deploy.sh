#!/bin/bash

# Configuración (Lee de variables de entorno)
AWS_REGION="${AWS_REGION:-us-east-1}"
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:?Variable AWS_ACCOUNT_ID no definida}"
ECR_REPOSITORY="${ECR_REPOSITORY:-ec2-cursor}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
EC2_INSTANCE_ID="${EC2_INSTANCE_ID:?Variable EC2_INSTANCE_ID no definida}"

ECR_REGISTRY="$AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
export ECR_IMAGE="$ECR_REGISTRY/$ECR_REPOSITORY:$IMAGE_TAG"

# Renderiza la imagen en el compose (así el account ID no queda en el repo)
COMPOSE_CONTENT=$(envsubst '${ECR_IMAGE}' < docker-compose.yml | base64 -w0)

# 1️⃣ **Login en ECR**
echo "🔑 Autenticando en AWS ECR..."
aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $ECR_REGISTRY

# 2️⃣ **Construcción y subida de la imagen**
echo "🐳 Construyendo la imagen Docker..."
docker build -t $ECR_REPOSITORY .
echo "🏷 Etiquetando imagen..."
docker tag $ECR_REPOSITORY:$IMAGE_TAG $ECR_IMAGE
echo "📤 Subiendo imagen a AWS ECR..."
docker push $ECR_IMAGE

# 3️⃣ **Ejecutar en EC2 vía SSM**
echo "🚀 Desplegando en EC2 a través de AWS SSM..."

aws ssm send-command \
    --document-name "AWS-RunShellScript" \
    --targets "[{\"Key\":\"instanceids\",\"Values\":[\"$EC2_INSTANCE_ID\"]}]" \
    --parameters "commands=[
      \"echo $COMPOSE_CONTENT | base64 -d > /home/ubuntu/docker-compose.yml\",
      \"/usr/bin/aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $ECR_REGISTRY >> /tmp/deploy.log 2>&1\",
      \"docker pull $ECR_IMAGE >> /tmp/deploy.log 2>&1\",
      \"docker compose -f /home/ubuntu/docker-compose.yml down >> /tmp/deploy.log 2>&1\",
      \"docker compose -f /home/ubuntu/docker-compose.yml up -d >> /tmp/deploy.log 2>&1\"
    ]" \
    --region $AWS_REGION

echo "✅ Despliegue iniciado en EC2. Verifica la instancia en AWS."


