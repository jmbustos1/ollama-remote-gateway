# Remote LLM Execution Gateway

This project allows you to offload the execution of LLM prompts to a **remote machine with an integrated GPU**, eliminating the need for GPU power or disk space on your local working machine. The key idea is to install any LLM model (via [Ollama](https://ollama.com/)) on a remote GPU-enabled host and tunnel access to it through a lightweight EC2 instance.

### 💡 Why?

- No need to run heavy models locally.
- No need for an expensive EC2 GPU instance running 24/7.
- Much cheaper than using managed LLM services or tools like Cursor.

**Trade-off:** Your GPU remote machine must stay online, but the cost is usually much lower than cloud alternatives.

---
## 🎯 Learning Objectives

- Understand and apply **SSH tunneling** as a powerful technique for IoT scenarios and remote development workflows.
- Gain hands-on experience with **Ollama**, a lightweight tool to integrate and run LLMs in Linux environments.
- Perform **hardware benchmarking** by evaluating the performance of different LLM models and prompt executions on remote GPUs.

---

## 🏗️ Architecture

![Architecture Diagram](assets/Screenshot_from_2025-06-22_02-27-42.png)

---

## ⚙️ Hardware Requirements

- **EC2 Instance (Gateway):**
    
    Used only to expose a public IP or DNS. It can be small and stopped when not in use.
    
- **Remote Machine with GPU:**
    
    The main server where the LLM model runs via Ollama.
    
- **Working Machine (Client):**
    
    The machine from which you send prompts.
    

---

## 🧰 Software Requirements

- **Ollama:** Local LLM server.
- **LLM model:** Any model supported by Ollama (e.g. `deepseek-coder`).
- **Docker:** Used to deploy the EC2 gateway if desired.
- **Golang:** Lightweight HTTP reverse proxy (`main.go`) running in Docker on the EC2.
- **Terraform + AWS CLI:** Provision the EC2, security group, IAM role, ECR repo and SSM agent.

---

## 🔀 How the traffic flows

```
Laptop ──HTTP :8100──► EC2 [Go proxy :8100 → 172.17.0.1:1234] ──reverse SSH tunnel──► GPU machine [Ollama :11434]
```

1. The GPU machine opens an outbound SSH connection to the EC2 with `-R`, so port `1234` on the EC2 forwards to `localhost:11434` (Ollama) on the GPU machine.
2. The Go proxy (Docker container, host port `8100`) forwards every request to `172.17.0.1:1234`, i.e. the tunnel end on the EC2 host. `GatewayPorts yes` is needed so the tunnel listens beyond loopback and the container can reach it.
3. The security group only opens `22`, `443` and `8100`, so clients talk to `http://<EC2_PUBLIC_IP>:8100`.

---

## 🚀 Installation

### ☁️ 1. Provision the EC2 gateway

```
cp .env.example .env            # fill AWS_ACCOUNT_ID
cd terraform
terraform apply                 # needs vpc_id in terraform.tfvars

# Extract the generated SSH key
terraform output -raw ssh_private_key > my-ec2-key.pem
chmod 400 my-ec2-key.pem

terraform output -raw ec2_public_ip
terraform output -raw ec2_instance_id   # put it in .env as EC2_INSTANCE_ID
```

Debug the bootstrap from inside the instance with `sudo cat /var/log/cloud-init-output.log`.

### 🐳 2. Deploy the proxy

```
source .env && ./deploy.sh
```

Builds the image, pushes it to ECR and runs `docker compose up` on the EC2 through SSM. For local testing use `docker compose -f docker-compose-local.yml up --build`.

### 🖥️ 3. Remote GPU Machine

```
# Install Ollama
curl -fsSL https://ollama.com/install.sh | sh

# Start Ollama server
OLLAMA_HOST=0.0.0.0 ollama serve

# Run the model
ollama run deepseek-coder:6.7b --keepalive=-1m
```

### 🛠️ 4. EC2 Gateway Setup

```
ssh -i my-ec2-key.pem ubuntu@<EC2_PUBLIC_IP>

# Enable GatewayPorts
sudo nano /etc/ssh/sshd_config

# Modify or add the following line:
GatewayPorts yes

# Restart SSH service
sudo systemctl restart sshd
```

### 🔁 5. Open the tunnel (from the GPU machine)

```
# Copy my-ec2-key.pem to the GPU machine first
ssh -i my-ec2-key.pem -N -R 0.0.0.0:1234:localhost:11434 ubuntu@<EC2_PUBLIC_IP>
```

The tunnel lives as long as this command runs; reopen it after a disconnect.

**Test the tunnel on EC2:**

```
curl http://localhost:1234/api/generate -H "Content-Type: application/json" -d '{
  "model": "deepseek-coder:6.7b",
  "prompt": "escribe una función en python que sume dos números"
}'
```

## 💻 Working Machine (Your Laptop)

```
nc -v <EC2_PUBLIC_IP> 8100   # port reachable?

curl http://<EC2_PUBLIC_IP>:8100/api/generate -H "Content-Type: application/json" -d '{
  "model": "deepseek-coder:6.7b",
  "prompt": "escribe una función en python que sume dos números"
}'
```

---

## 🧹 Teardown

ECR repos with images block `terraform destroy`, so empty it first:

```
aws ecr list-images --repository-name ec2-cursor --query 'imageIds[*]' --output json \
  | jq -c '.[]' | while read img; do aws ecr batch-delete-image --repository-name ec2-cursor --image-ids "$img"; done

cd terraform && terraform destroy
```
