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
- [Environments](#-environments)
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
Image scanned (Trivy gate) and pushed to Docker Hub with an SBOM
          ↓
Terraform creates the staging namespace
          ↓
Ansible applies the manifests, pins the Deployment to that build tag,
waits for health, and rolls back if it never becomes ready
          ↓
Staging verified: live image and /api/info must report this build
          ↓
Human approval (Jenkins input step)
          ↓
The same image is promoted to the production namespace
          ↓
http://staging.drydock.local:8081  ·  http://drydock.local:8081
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
│  │   │  • Docker CLI • kubectl • Terraform • Ansible  │ │ │
│  │   │  • Trivy • hadolint • kubeconform • Python     │ │ │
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
| **Trivy** | Image CVE gate, SBOM, secret scan | Inside Jenkins |
| **hadolint** | Dockerfile lint | Inside Jenkins |
| **flake8 / yamllint** | Python and YAML lint | Inside Jenkins |
| **pip-audit** | Dependency vulnerability audit | Inside Jenkins |
| **kubeconform** | Manifest schema validation | Inside Jenkins |
| **pytest + coverage** | Unit tests, 80% gate | Inside Jenkins |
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
│   ├── Dockerfile              # Jenkins + docker, kubectl, terraform, ansible, trivy, hadolint
│   └── plugins.txt             # Plugins installed at image build time
├── tests/
│   └── test_app.py             # pytest suite run by the pipeline
├── .yamllint.yml               # Lint config the pipeline uses
├── pytest.ini                  # Coverage gate (80%) for local and CI runs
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

Jenkins needs Docker CLI, kubectl, Terraform, Ansible and the scanners (Trivy, hadolint, kubeconform) inside its container. We build a custom image.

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
k3d cluster create drydock \
  --api-port 127.0.0.1:6445 \
  --port "8081:80@loadbalancer"
```

Verify:

```bash
kubectl get nodes
```

You should see `k3d-drydock-server-0` in `Ready` state.

### 5. Jenkins ↔ Kubernetes Integration

Because the kubeconfig uses `host.docker.internal` (which resolves differently inside vs. outside containers), add an alias on WSL:

```bash
sudo sh -c 'echo "127.0.0.1 host.docker.internal" >> /etc/hosts'
kubectl config set-cluster k3d-drydock --server=https://host.docker.internal:46441
```

> Replace `46441` with the port from `docker port k3d-drydock-serverlb` — it's the `->6443/tcp` mapping.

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

Eleven stages, four of which run in parallel. Nothing is published before the
quality gates pass, and nothing is deployed that has not been scanned.

| Stage | Gate | What it does |
|-------|------|--------------|
| **Checkout** | — | Records the commit SHA, sets the build description |
| **Prepare** | — | Creates one venv with the CI toolchain, reused by every gate |
| **Quality Gates** (parallel, fail-fast) | **blocking** | Six gates run at once — see below |
| **Build Image** | — | Builds `sanchari8/drydock:<build-number>`, immutable tag |
| **Scan Image** | **blocking** | Trivy: fails on a fixable HIGH/CRITICAL; emits a CycloneDX SBOM |
| **Publish Image** | — | Pushes the tag, records the image digest as an artefact |
| **Deploy Staging** | — | Terraform the namespace, Ansible applies and health-gates |
| **Verify Staging** | **blocking** | Asserts the live image equals `$IMAGE:$TAG` and `/api/info` reports the build |
| **Approve Production** | **manual** | `input` step: a human promotes the same artefact |
| **Deploy Production** | — | Same playbook, production namespace and host |
| **Verify Production** | **blocking** | Same assertions, plus `environment == production` |

The six parallel gates:

| Gate | Tool | Fails the build when |
|------|------|----------------------|
| Lint Python | `flake8` | Any style or unused-import error |
| Lint YAML and Dockerfiles | `yamllint`, `hadolint` | Malformed YAML, unpinned packages, root user, shell-form `CMD` |
| Validate Manifests | `kubeconform` | A manifest does not match the real API schema |
| Unit Tests | `pytest` + coverage | A test fails, or coverage drops below 80% |
| Secret Scan | `trivy fs --scanners secret` | A credential-looking string is committed |
| Dependency Audit | `pip-audit` | A runtime dependency has a known CVE |

Two decisions carry most of the practical value. The image is built **once** and
promoted, never rebuilt per environment, so what was tested is what ships. And
the last stage does not trust the pipeline: it compares the live image string
against `$IMAGE:$TAG` and calls `/api/info` to confirm the running version,
failing if either disagrees. A pipeline that goes green without checking is a
pipeline that lies.

```groovy
stage('Quality Gates') {
    failFast true
    parallel {
        stage('Lint Python')            { steps { sh '. .venv/bin/activate && flake8 app.py tests' } }
        stage('Validate Manifests')     { steps { sh 'kubeconform -strict -ignore-missing-schemas k8s/' } }
        stage('Unit Tests')             { steps { sh '. .venv/bin/activate && python -m pytest --junitxml=build/reports/junit.xml' } }
        stage('Secret Scan')            { steps { sh 'trivy fs --scanners secret --exit-code 1 .' } }
        stage('Dependency Audit')       { steps { sh '. .venv/bin/activate && pip-audit -r requirements.txt' } }
    }
}
```

Reports are not just console output: `junit` publishes the test results in the
build page, and the SBOM, coverage XML and image digest are archived as build
artefacts. See `Jenkinsfile` for the full definition.

---

## 🌍 Environments

One cluster, two namespaces, one image. Promotion is a variable, not a rebuild.

| Environment | Namespace | Host | Deploy trigger |
| --- | --- | --- | --- |
| staging | `drydock-staging` | `staging.drydock.local:8081` | every green build |
| production | `drydock-prod` | `drydock.local:8081` | manual approval |

Both hostnames resolve to `127.0.0.1`, and Traefik routes on the `Host` header,
so one load balancer port serves both:

```bash
grep -q staging.drydock.local /etc/hosts || \
  echo "127.0.0.1 staging.drydock.local drydock.local" | sudo tee -a /etc/hosts
```

`make hosts` does the same thing. The page reports which environment it is, so a
misrouted request is obvious rather than subtle.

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
   git init -b main
   git add .
   git commit -m "feat: release rehearsal platform with gated deploys"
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

After the pipeline succeeds, both environments are live:

```
http://staging.drydock.local:8081     # deployed automatically
http://drydock.local:8081             # promoted after approval
```

The page shows the pod name, the image version (the build number) and the
environment — so "which build is this, and where am I?" is answered by looking at
it. Refresh a few times and you may hit different pods, which is the Service
load-balancing across two replicas.

Both hostnames need the `/etc/hosts` entry from the [Environments](#-environments)
section, and Traefik routes on the `Host` header. Without the entry, `curl` sends
`Host: 127.0.0.1` and neither ingress rule matches.

**Useful commands:**

```bash
# From WSL host
kubectl get pods -n drydock-staging -o wide
kubectl get pods -n drydock-prod -o wide
kubectl logs -n drydock-staging -l app=drydock
kubectl rollout history deployment/drydock -n drydock-prod

# Which image is actually live?
kubectl -n drydock-prod get deploy drydock -o jsonpath='{.spec.template.spec.containers[0].image}'

# From inside Jenkins
docker exec -it jenkins kubectl get all -n drydock-staging
```

---

## ✅ Tests

The pipeline runs these before it builds anything, and every one of them has a
local equivalent:

```bash
make venv       # one venv with the CI toolchain
make test       # pytest, 80% coverage gate
make lint       # flake8, yamllint, hadolint
make validate   # kubeconform against real API schemas
make audit      # pip-audit on requirements.txt
make scan       # build the image, Trivy gate, write an SBOM
```

Nine tests cover the index page, the request counter, both probes, the JSON info
endpoint, the environment field and the uptime formatter — 100% of `app.py`. They
are deliberately small: the point of the gate is that a broken commit never
becomes a published image, and a test suite that takes 30 seconds will actually
be run.

`.github/workflows/tests.yml` runs the same suite on GitHub, so the repo is
verifiable without Docker, Jenkins or k3d — useful for a reviewer who just
wants to see it green.

---

## 🖥 Running Locally (without Jenkins)

Useful for iterating on the app without waiting on a pipeline:

```bash
make cluster-up    # k3d cluster + /etc/hosts entries (once)
make test          # the same pytest run as the pipeline
make run           # serve on http://localhost:5000
make deploy        # terraform + ansible into staging
make deploy-prod   # the same release into production
make url           # both environment URLs
make destroy       # remove both namespaces
```

`make` with no argument lists every target.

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
| `pip-audit` fails the build | A runtime dependency has a known CVE | Bump the package in `requirements.txt`; the gate is meant to block |
| `hadolint` flags the Dockerfile | Unpinned apt package, root user, or shell-form `CMD` | Fix the Dockerfile; `hadolint Dockerfile` locally shows the same rule |
| Both environments serve the same app | Traefik matched the catch-all rule, not your host | Check `/etc/hosts` and `kubectl -n drydock-staging get ingress -o yaml` |
| Pipeline waits forever after staging | The approval gate is open | Open the build in Jenkins and click **Promote** |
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
- **Parallel quality gates** — lint, tests, schema validation, secret scan and dependency audit run at once, and fail fast
- **Supply-chain hygiene** — an immutable image tag, a vulnerability gate before publication, an SBOM and an image digest archived per build
- **Gated promotion** — one image built once, deployed to staging automatically, and promoted to production by a human

---

## 🚀 Future Enhancements

Ideas to extend this POC:

- [ ] **ArgoCD** for GitOps-style deployment (replacing direct Ansible apply)
- [ ] **Terraform** to provision the entire k3d cluster, not just the namespace
- [ ] **Multi-environment** — separate `dev`, `staging`, `prod` namespaces with promotion stages
- [x] **Automated testing** — a pytest stage runs before the image is built
- [x] **Security scanning** — Trivy gates the image, scans the tree for secrets, and emits an SBOM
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
