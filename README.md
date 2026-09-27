# 🚀 Full-Stack CI/CD Pipeline POC

A complete, hands-on proof-of-concept demonstrating a modern CI/CD pipeline built on **Jenkins, Terraform, Ansible, Docker, and Kubernetes (k3d)** — running entirely on Windows with WSL 2.

This project takes code from a GitHub push all the way to a running, publicly-accessible application, with every infrastructure and deployment step automated.

---

## 📖 Table of Contents

- [Overview](#-overview)
- [Architecture](#-architecture)
- [Tech Stack](#-tech-stack)
- [Project Structure](#-project-structure)
- [Prerequisites](#-prerequisites)
- [Setup Guide](#-setup-guide)
  - [1. Windows & WSL 2](#1-windows--wsl-2)
  - [2. Docker Desktop](#2-docker-desktop)
  - [3. Jenkins (Custom Docker Image)](#3-jenkins-custom-docker-image)
  - [4. Kubernetes Cluster (k3d)](#4-kubernetes-cluster-k3d)
  - [5. Jenkins ↔ Kubernetes Integration](#5-jenkins--kubernetes-integration)
- [The CI/CD Pipeline](#-the-cicd-pipeline)
- [Running the Pipeline](#-running-the-pipeline)
- [Accessing the App](#-accessing-the-app)
- [Troubleshooting](#-troubleshooting)
- [What This Demonstrates](#-what-this-demonstrates)
- [Future Enhancements](#-future-enhancements)

---

## 🎯 Overview

This project is a **learning-focused POC** that wires together the core tools of a modern DevOps workflow. It answers the question: *"What does a real CI/CD pipeline look like from end to end?"*

**The flow:**

```
Developer pushes code to GitHub
          ↓
Jenkins detects the change (webhook)
          ↓
Terraform creates the target namespace
          ↓
Ansible deploys the Kubernetes manifests
          ↓
Jenkins builds a Docker image
          ↓
Jenkins pushes the image to Docker Hub
          ↓
App runs on a k3d Kubernetes cluster
          ↓
Accessible at http://localhost:8081
```

Every step runs locally — no cloud costs, no external dependencies beyond Docker Hub.

---

## 🏗 Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                     Windows 11 Host                          │
│                                                              │
│  ┌────────────────────────────────────────────────────────┐ │
│  │                  WSL 2 (Ubuntu)                        │ │
│  │                                                        │ │
│  │   ┌──────────────┐      ┌──────────────────────────┐   │ │
│  │   │   Docker     │      │   k3d Kubernetes Cluster │   │ │
│  │   │   Desktop    │◄────►│   (Docker containers)    │   │ │
│  │   └──────┬───────┘      └──────────┬───────────────┘   │ │
│  │          │                          │                   │ │
│  │          ▼                          ▼                   │ │
│  │   ┌──────────────────────────────────────────────┐     │ │
│  │   │         Jenkins (Docker container)           │     │ │
│  │   │  • Docker CLI  • kubectl  • Terraform  • Ansible │ │ │
│  │   └──────────────────────────────────────────────┘     │ │
│  │                          │                              │ │
│  │                          ▼                              │ │
│  │                   GitHub Webhook                        │ │
│  └────────────────────────────────────────────────────────┘ │
│                                                              │
│  Browser: http://localhost:8080  (Jenkins)                   │
│           http://localhost:8081  (Deployed app)              │
└─────────────────────────────────────────────────────────────┘
```

**Key design decision:** Jenkins runs in a Docker container with a mounted Docker socket and kubeconfig, giving it the ability to build images and deploy to the cluster — without installing anything directly on Windows.

---

## 🧰 Tech Stack

| Tool | Role | Where It Runs |
|------|------|---------------|
| **Windows 11** | Host OS | — |
| **WSL 2 (Ubuntu)** | Linux environment | Windows |
| **Docker Desktop** | Container runtime | Windows + WSL |
| **Jenkins** | CI/CD orchestration | Docker container |
| **k3d** | Lightweight Kubernetes | Docker containers |
| **kubectl** | Kubernetes CLI | Inside Jenkins |
| **Terraform** | Infrastructure as Code | Inside Jenkins |
| **Ansible** | Configuration management | Inside Jenkins |
| **Docker Hub** | Container registry | Cloud |
| **GitHub** | Source control + webhooks | Cloud |

---

## 📁 Project Structure

```
devops_project_1/
├── app.py                      # Flask application
├── requirements.txt            # Python dependencies
├── Dockerfile                  # Container build instructions
├── Jenkinsfile                 # Pipeline definition
├── k8s/                        # Kubernetes manifests
│   ├── deployment.yaml
│   ├── service.yaml
│   └── ingress.yaml
├── terraform/                  # Terraform configuration
│   └── main.tf                 # Creates the cicd-poc namespace
├── ansible/                    # Ansible automation
│   └── deploy.yml              # Deploys manifests via kubernetes.core
└── README.md                   # You are here
```

---

## ✅ Prerequisites

Before you begin, ensure you have:

- **Windows 11** with WSL 2 enabled
- **Docker Desktop** installed and running (with WSL 2 backend)
- **Ubuntu** distribution installed in WSL 2
- A **GitHub** account
- A **Docker Hub** account
- Basic familiarity with the Linux terminal

---

## 🛠 Setup Guide

### 1. Windows & WSL 2

Verify WSL is running version 2:

```powershell
wsl.exe -l -v
```

You should see `Ubuntu` with `VERSION 2`. If it's version 1, upgrade:

```powershell
wsl.exe --set-version Ubuntu 2
```

Set Ubuntu as your default distro (so `wsl` lands you there, not in `docker-desktop`):

```powershell
wsl.exe --set-default Ubuntu
```

### 2. Docker Desktop

1. Install Docker Desktop for Windows.
2. Enable **WSL 2 integration** for Ubuntu:
   - Docker Desktop → **Settings** → **Resources** → **WSL Integration**
   - Toggle **Ubuntu** ON
   - Click **Apply & Restart**

Verify inside WSL:

```bash
docker --version
docker ps
```

### 3. Jenkins (Custom Docker Image)

Jenkins needs Docker CLI, kubectl, Terraform, and Ansible inside its container. We build a custom image.

Create `~/jenkins-docker/Dockerfile`:

```dockerfile
FROM jenkins/jenkins:lts

USER root

# Install Docker CLI
RUN apt-get update && \
    apt-get install -y ca-certificates curl gnupg lsb-release unzip python3-pip && \
    mkdir -p /etc/apt/keyrings && \
    curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list && \
    apt-get update && \
    apt-get install -y docker-ce-cli

# Install kubectl
RUN curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl" && \
    install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl && \
    rm kubectl

# Install Terraform
RUN curl -fsSL https://apt.releases.hashicorp.com/gpg | gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg && \
    echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" > /etc/apt/sources.list.d/hashicorp.list && \
    apt-get update && \
    apt-get install -y terraform

# Install Ansible + Kubernetes Python library
RUN pip3 install --break-system-packages ansible kubernetes PyYAML jsonpatch

# Allow jenkins user to use Docker
RUN groupadd -f docker && usermod -aG docker jenkins

USER jenkins
```

Build and run:

```bash
cd ~/jenkins-docker
docker build -t jenkins-docker .

docker network create jenkins

docker run -d --name jenkins \
  --network jenkins \
  --add-host host.docker.internal:host-gateway \
  -p 8080:8080 -p 50000:50000 \
  -v jenkins_home:/var/jenkins_home \
  -v /var/run/docker.sock:/var/run/docker.sock \
  jenkins-docker
```

Get the initial admin password:

```bash
docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```

Visit `http://localhost:8080`, unlock Jenkins, install **suggested plugins**, and create an admin user.

**Install the Ansible Kubernetes collection:**

```bash
docker exec -it jenkins ansible-galaxy collection install kubernetes.core
```

**Install additional Jenkins plugins:**
- Git plugin (usually pre-installed)
- Docker Pipeline
- Kubernetes CLI
- Credentials Binding

### 4. Kubernetes Cluster (k3d)

Install k3d on WSL:

```bash
curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash
k3d version
```

Install kubectl if not present:

```bash
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
rm kubectl
```

Create the cluster:

```bash
k3d cluster create mycluster \
  --api-port 127.0.0.1:6445 \
  --port "8081:80@loadbalancer"
```

Verify:

```bash
kubectl get nodes
```

You should see `k3d-mycluster-server-0` in `Ready` state.

### 5. Jenkins ↔ Kubernetes Integration

Because the kubeconfig uses `host.docker.internal` (which resolves differently inside vs. outside containers), add an alias on WSL:

```bash
sudo sh -c 'echo "127.0.0.1 host.docker.internal" >> /etc/hosts'
kubectl config set-cluster k3d-mycluster --server=https://host.docker.internal:46441
```

> Replace `46441` with the port from `docker port k3d-mycluster-serverlb` — it's the `->6443/tcp` mapping.

Restart Jenkins with the kubeconfig mounted:

```bash
docker rm -f jenkins
docker run -d --name jenkins \
  --network jenkins \
  --add-host host.docker.internal:host-gateway \
  -p 8080:8080 -p 50000:50000 \
  -v jenkins_home:/var/jenkins_home \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v ~/.kube:/var/jenkins_home/.kube \
  jenkins-docker
```

Fix permissions (they reset on container recreation):

```bash
docker exec -u root jenkins chmod 666 /var/run/docker.sock
docker exec -u root jenkins chmod 644 /var/jenkins_home/.kube/config
```

Verify Jenkins can reach the cluster:

```bash
docker exec -it jenkins kubectl get nodes
```

---

## 🔄 The CI/CD Pipeline

The `Jenkinsfile` defines six stages:

| Stage | What It Does |
|-------|--------------|
| **Checkout** | Jenkins pulls the latest code from GitHub |
| **Build Docker Image** | Builds `sanchari8/cicd-poc:<build-number>` and `:latest` |
| **Push to Docker Hub** | Authenticates with stored credentials and pushes both tags |
| **Terraform Init & Apply** | Creates the `cicd-poc` Kubernetes namespace |
| **Ansible Deploy** | Applies Kubernetes manifests via the `kubernetes.core` collection |
| **Verify Deployment** | Lists pods, services, and ingress to confirm success |

```groovy
pipeline {
    agent any
    environment {
        DOCKERHUB_USER = 'sanchari8'
        APP_NAME       = 'cicd-poc'
        IMAGE          = "${DOCKERHUB_USER}/${APP_NAME}"
        TAG            = "${BUILD_NUMBER}"
        NAMESPACE      = 'cicd-poc'
    }
    stages {
        stage('Checkout')              { steps { sh 'ls -la' } }
        stage('Build Docker Image')    { steps { sh 'docker build -t $IMAGE:$TAG -t $IMAGE:latest .' } }
        stage('Push to Docker Hub')    {
            steps {
                withCredentials([usernamePassword(credentialsId: 'dockerhub-creds',
                    usernameVariable: 'DOCKER_USER', passwordVariable: 'DOCKER_PASS')]) {
                    sh 'echo $DOCKER_PASS | docker login -u $DOCKER_USER --password-stdin'
                    sh 'docker push $IMAGE:$TAG && docker push $IMAGE:latest'
                }
            }
        }
        stage('Terraform')             {
            steps { dir('terraform') { sh 'terraform init && terraform apply -auto-approve' } }
        }
        stage('Ansible Deploy')        { steps { sh 'ansible-playbook ansible/deploy.yml' } }
        stage('Verify Deployment')     { steps { sh 'kubectl get pods,svc,ingress -n $NAMESPACE' } }
    }
    post {
        success { echo "✅ Live at http://localhost:8081" }
        failure { echo "❌ Check logs above." }
    }
}
```

---

## ▶️ Running the Pipeline

### First-time setup

1. **Create the Docker Hub repo** — `sanchari8/cicd-poc` (empty is fine).
2. **Add Jenkins credentials** — `Manage Jenkins` → `Credentials` → `System` → `Global` → `Add Credentials`:
   - Kind: **Username with password**
   - Username: your Docker Hub username
   - Password: your Docker Hub password or access token
   - ID: `dockerhub-creds` **(must match the Jenkinsfile exactly)**
3. **Push your code** to GitHub:

   ```bash
   cd ~/devops_project_1
   git init
   git add .
   git commit -m "Initial CI/CD POC"
   git branch -M main
   git remote add origin https://github.com/<your-username>/devops_project_1.git
   git push -u origin main
   ```

4. **Create the Jenkins job**:
   - `New Item` → `cicd-poc` → **Pipeline**
   - Pipeline script from SCM → Git
   - Repo URL: your GitHub URL
   - Branch: `*/main`
   - Script path: `Jenkinsfile`
   - **Save**

5. **Set up the webhook** (optional for auto-triggering):
   - Expose Jenkins with ngrok: `ngrok http 8080`
   - In GitHub: `Settings` → `Webhooks` → `Add webhook`
   - Payload URL: `https://<ngrok-url>/github-webhook/`
   - Content type: `application/json`
   - Trigger: **Just the push event**

### Running a build

- **Manually:** Click **Build Now** in the Jenkins job.
- **Automatically:** Push a change to `main` — the webhook triggers a build.

---

## 🌐 Accessing the App

Once the pipeline succeeds, open:

```
http://localhost:8081
```

You'll see your Flask app's response. Refresh a few times — you may hit different pods, proving the two replicas are load-balanced.

**Useful commands:**

```bash
# From WSL host
kubectl get pods -n cicd-poc
kubectl logs -n cicd-poc -l app=cicd-poc
kubectl describe pod -n cicd-poc -l app=cicd-poc

# From inside Jenkins
docker exec -it jenkins kubectl get all -n cicd-poc
```

---

## 🐛 Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `docker: not found` inside Jenkins | Custom image not built with Docker CLI | Rebuild image and recreate container |
| `kubectl get nodes` hangs inside Jenkins | kubeconfig uses `127.0.0.1` (container's loopback) | Set server to `https://host.docker.internal:46441` |
| `permission denied` on docker.sock | Socket permissions reset on container recreate | `docker exec -u root jenkins chmod 666 /var/run/docker.sock` |
| `ImagePullBackOff` | Image not pushed to Docker Hub | Run the pipeline (push stage), or push manually |
| `k8s/ does not exist` | Manifests missing from repo | Create `k8s/` folder with the three YAML files |
| Jenkins can't reach GitHub webhook | GitHub can't see `localhost:8080` | Use ngrok to expose Jenkins |
| k3d cluster creation hangs | Known WSL2 + Docker Desktop issue | Recreate with `--api-port 127.0.0.1:6445` |

---

## 🎓 What This Demonstrates

By completing this project, you've practiced:

- **Containerizing Jenkins** with a custom image that bundles Docker, kubectl, Terraform, and Ansible
- **Running Kubernetes locally** with k3d (no cloud dependencies)
- **Cross-environment networking** — making a container reach a host-exposed service via `host.docker.internal`
- **Infrastructure as Code** with Terraform managing a Kubernetes namespace
- **Configuration management** with Ansible's `kubernetes.core` collection
- **Full CI/CD orchestration** — GitHub → Jenkins → Docker Hub → Kubernetes
- **Debugging real issues** — permission failures, DNS resolution, certificate SANs, and container networking quirks

---

## 🚀 Future Enhancements

Ideas to extend this POC:

- [ ] **ArgoCD** for GitOps-style deployment (replacing direct Ansible apply)
- [ ] **Terraform** to provision the entire k3d cluster, not just the namespace
- [ ] **Multi-environment** — separate `dev`, `staging`, `prod` namespaces with promotion stages
- [ ] **Automated testing** — add a pytest stage between build and deploy
- [ ] **Security scanning** — Trivy or Snyk for container image vulnerability checks
- [ ] **Slack notifications** — alert on build success/failure
- [ ] **Remote state** — move Terraform state to S3 or a Kubernetes backend
- [ ] **Build agents** — use Kubernetes pods as dynamic Jenkins agents
- [ ] **Ingress with TLS** — cert-manager + Let's Encrypt for HTTPS

---

## 📜 License

This project is for educational purposes. Use it freely as a learning reference.

---

## 🙏 Acknowledgments

Inspired by the many full-stack CI/CD tutorials in the DevOps community, including [Nicholas Perry's Medium article](https://medium.com/@naperry2011/full-stack-ci-cd-with-jenkins-terraform-ansible-docker-and-kubernetes-02edcfe57285) on the same topic.

---

**Built with ☕ and a lot of `docker exec -it jenkins bash`.**
