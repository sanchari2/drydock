# ⚓ drydock

**A self-hosted release rehearsal environment: GitHub → Jenkins → Docker Hub → k3d, with health-gated deploys and automatic rollback.**

drydock answers one question cheaply: *would this delivery path survive production?* It runs the whole path — test, build, validate, deploy, verify, roll back — against a disposable Kubernetes cluster on a laptop, so a broken Jenkinsfile, a wrong probe or a stale image tag is found before it reaches a cloud account or a shared staging environment.

Built with **Jenkins, Terraform, Ansible, Docker and k3d**. Runs on Windows 11 with WSL 2 at zero cloud cost.

---

## 📖 Table of Contents

- [Why this exists](#-why-this-exists)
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
- [Tests](#-tests)
- [Running Locally (without Jenkins)](#-running-locally-without-jenkins)
- [Troubleshooting](#-troubleshooting)
- [What This Demonstrates](#-what-this-demonstrates)
- [Future Enhancements](#-future-enhancements)

---

## 🎯 Why this exists

Teams usually discover their delivery path is broken at the worst possible moment: a release is cut, the new pods never become ready, and the previous version has already been replaced. The causes are mundane — a manifest typo, a probe on the wrong path, a pipeline that pushed `:latest` and deployed something else, a rollback nobody scripted.

Testing that path properly normally needs a cloud account, a shared staging cluster and a change window. drydock makes the path itself testable: one command brings up a production-shaped cluster, and the pipeline runs the same steps it would run anywhere.

| The problem | What drydock does about it |
| --- | --- |
| "Does my Jenkinsfile actually work?" | The whole pipeline runs locally, end to end, in a couple of minutes |
| "Did the deploy put the *right* image live?" | The pipeline asserts the cluster's image equals `$IMAGE:$TAG` **and** that `/api/info` reports the same build number |
| "A bad release took the app down" | Ansible rolls back to the previous revision automatically, then fails the build saying so |
| "A manifest typo reached the cluster" | `kubeconform` validates every manifest against real API schemas before an image is built |
| "Staging is expensive and contended" | k3d on a laptop: no cloud spend, no queue for an environment |
| "Onboarding takes a week" | `make cluster-up && make deploy` gives a new engineer a running stack with probes, limits and ingress |

It is not a production platform — one node, no TLS, no secret manager, no HA control plane. It is the rehearsal room next to one.

**The flow:**

```
Developer pushes code to GitHub
          ↓
Jenkins detects the change (webhook)
          ↓
pytest and kubeconform run in a venv (fails fast, before any image exists)
          ↓
Docker image built and tagged with the build number
          ↓
Image pushed to Docker Hub
          ↓
Terraform creates the target namespace
          ↓
Ansible applies the manifests and pins the Deployment to that build tag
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
drydock/
├── app.py                      # Flask app: pod name, version, health endpoints
├── requirements.txt            # Runtime dependencies (Flask, gunicorn)
├── requirements-dev.txt        # pytest, used by the pipeline's test stage
├── Dockerfile                  # Multi-stage, non-root, gunicorn on :5000
├── Jenkinsfile                 # Seven-stage pipeline definition
├── Makefile                    # Local shortcuts: test, build, run, cluster-up
├── k8s/
│   ├── deployment.yaml         # 2 replicas, probes, limits, read-only root FS
│   ├── service.yaml            # ClusterIP 80 -> 5000
│   └── ingress.yaml            # Traefik, exposed on localhost:8081
├── terraform/
│   ├── main.tf                 # Creates the namespace (kubeconfig path expanded)
│   ├── variables.tf
│   └── outputs.tf
├── ansible/
│   ├── deploy.yml              # Applies manifests, pins the build's image tag
│   └── requirements.yml        # kubernetes.core collection
├── jenkins/
│   ├── Dockerfile              # Jenkins + docker CLI, kubectl, terraform, ansible
│   └── plugins.txt             # Plugins installed at image build time
├── tests/
│   └── test_app.py             # pytest suite run by the pipeline
├── .gitignore
├── .dockerignore
├── LICENSE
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

The image is in the repo at `jenkins/Dockerfile` — pinned kubectl, Terraform and Ansible versions, plus `jenkins/plugins.txt` so the plugin set is reproducible instead of clicked through by hand. Build and run:

```bash
cd ~/drydock/jenkins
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

Visit `http://localhost:8080`, unlock Jenkins with that password, and create an admin user. The plugins from `jenkins/plugins.txt` are already installed — skip the "Install suggested plugins" step.

**Install the Ansible Kubernetes collection:**

```bash
docker exec -it jenkins ansible-galaxy collection install kubernetes.core
```

**Jenkins plugins:** already installed from `jenkins/plugins.txt` (Git, Docker Pipeline, Kubernetes CLI, Credentials Binding, Pipeline Stage View). To add one, append it to that file and rebuild the image — don't install plugins through the UI, or the image stops being reproducible.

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

The `Jenkinsfile` defines seven stages:

| Stage | What It Does |
|-------|--------------|
| **Checkout** | Jenkins pulls the latest code from GitHub |
| **Test** | Creates a venv in the workspace, runs `pytest`, then validates every manifest with `kubeconform` — a failure here stops the build before an image exists |
| **Build Docker Image** | Builds `sanchari8/drydock:<build-number>` and `:latest` |
| **Push to Docker Hub** | Authenticates with stored credentials and pushes both tags |
| **Terraform Init & Apply** | Creates the `drydock` namespace |
| **Ansible Deploy** | Applies the manifests, pins the Deployment to this build's tag, waits for health, and **rolls back automatically** if it never becomes ready |
| **Verify Deployment** | Asserts the cluster's image is this build's tag and that `/api/info` serves the same version, then dumps pods, service and ingress |

Two design decisions carry most of the practical value here. First, the manifests
say `:latest`, but Ansible patches the Deployment to `:<build-number>` immediately
after applying them — so the cluster runs the image this build produced, and the
page reports which one it is. Second, the last stage does not trust that: it
compares the live image string against `$IMAGE:$TAG` and calls `/api/info` to
confirm the running version, failing the build if either disagrees. A pipeline
that goes green without checking is a pipeline that lies.

```groovy
pipeline {
    agent any
    parameters {
        string(name: 'DOCKERHUB_USER', defaultValue: 'sanchari8')
        string(name: 'APP_NAME',      defaultValue: 'drydock')
        string(name: 'NAMESPACE',     defaultValue: 'drydock')
    }
    environment {
        IMAGE     = "${params.DOCKERHUB_USER}/${params.APP_NAME}"
        TAG       = "${env.BUILD_NUMBER}"
        NAMESPACE = "${params.NAMESPACE}"
    }
    stages {
        stage('Checkout')          { steps { sh 'ls -la' } }
        stage('Test')              { steps { sh 'python3 -m venv .venv && . .venv/bin/activate && pip install -q -r requirements-dev.txt && pytest -q' } }
        stage('Build Docker Image'){ steps { sh 'docker build --build-arg APP_VERSION=$TAG -t $IMAGE:$TAG -t $IMAGE:latest .' } }
        stage('Push to Docker Hub'){ /* withCredentials dockerhub-creds, then push both tags */ }
        stage('Terraform Init & Apply') { steps { dir('terraform') { sh 'terraform apply -auto-approve -var="namespace=$NAMESPACE"' } } }
        stage('Ansible Deploy')    { steps { sh "ansible-playbook ansible/deploy.yml -e image=$IMAGE -e image_tag=$TAG -e namespace=$NAMESPACE" } }
        stage('Verify Deployment') { steps { sh 'kubectl rollout status deployment/$APP_NAME -n $NAMESPACE' } }
    }
}
```

See `Jenkinsfile` for the full version, including the `post` block that dumps pod
state when a stage fails.

---

## ▶️ Running the Pipeline

### First-time setup

1. **Create the Docker Hub repo** — `sanchari8/drydock` (empty is fine).
2. **Add Jenkins credentials** — `Manage Jenkins` → `Credentials` → `System` → `Global` → `Add Credentials`:
   - Kind: **Username with password**
   - Username: your Docker Hub username
   - Password: your Docker Hub password or access token
   - ID: `dockerhub-creds` **(must match the Jenkinsfile exactly)**
3. **Push your code** to GitHub:

   ```bash
   cd ~/drydock
   git init
   git add .
   git commit -m "Initial CI/CD POC"
   git branch -M main
   git remote add origin https://github.com/<your-username>/drydock.git
   git push -u origin main
   ```

4. **Create the Jenkins job**:
   - `New Item` → `drydock` → **Pipeline**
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
kubectl get pods -n drydock
kubectl logs -n drydock -l app=drydock
kubectl describe pod -n drydock -l app=drydock

# From inside Jenkins
docker exec -it jenkins kubectl get all -n drydock
```

---

## ✅ Tests

The pipeline runs these before it builds anything, and you can run the same
command locally:

```bash
docker run --rm -v "$PWD":/app -w /app python:3.12-slim \
  sh -c "pip install -q -r requirements-dev.txt && pytest -q"
```

Eight tests cover the index page, the request counter, both probes, the JSON
info endpoint and the uptime formatter. They are deliberately small: the point
of the stage is that a broken commit never becomes a published image.

`.github/workflows/tests.yml` runs the same suite on GitHub, so the repo is
verifiable without Docker, Jenkins or k3d — useful for a reviewer who just
wants to see it green.

---

## 🖥 Running Locally (without Jenkins)

Useful for iterating on the app without waiting on a pipeline:

```bash
make test          # same pytest run as the pipeline
make build         # docker build
make run           # serve on http://localhost:5000
make cluster-up    # create the k3d cluster (once)
make deploy        # terraform + ansible
make url           # http://localhost:8081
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
| `kubeconform` fails in Test | A manifest does not match the API schema | Read the reported path — usually a misspelled probe field or a limit quoted as a string |
| "cluster runs X, expected Y" in Verify | The Deployment was patched elsewhere, or the push stage did not run | Check the Push stage, then `kubectl -n drydock get deploy drydock -o jsonpath='{..image}'` |
| A release failed but the app is still up | The automatic rollback worked | Expected. Fix forward; the previous revision is serving traffic |
| "No previous revision existed" after a failed first deploy | The first release has nothing to roll back to | `kubectl -n drydock rollout history deploy/drydock`, fix the cause, redeploy |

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
- **Health-gated releases** — a rollout that never becomes ready rolls itself back instead of leaving the namespace degraded
- **Deployment assertions** — proving the running artefact is the built artefact, rather than assuming the pipeline did what it said
- **Manifest validation in CI** — `kubeconform` against real API schemas, before anything is pushed

---

## 🚀 Future Enhancements

Ideas to extend this POC:

- [ ] **ArgoCD** for GitOps-style deployment (replacing direct Ansible apply)
- [ ] **Terraform** to provision the entire k3d cluster, not just the namespace
- [ ] **Multi-environment** — separate `dev`, `staging`, `prod` namespaces with promotion stages
- [x] **Automated testing** — a pytest stage runs before the image is built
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
