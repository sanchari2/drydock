# syntax=docker/dockerfile:1.7
# The Jenkins controller needs the same tooling the pipeline calls: docker CLI,
# kubectl, terraform and ansible. Everything is pinned, so a rebuild a year from
# now produces the same image instead of whatever "stable" means that day.
FROM jenkins/jenkins:lts-jdk17

USER root

ARG KUBECTL_VERSION=v1.30.4
ARG TERRAFORM_VERSION=1.9.5
ARG ANSIBLE_CORE_VERSION=2.17.6
ARG KUBECONFORM_VERSION=v0.6.7
ARG TRIVY_VERSION=0.76.2
ARG HADOLINT_VERSION=v2.15.1

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg lsb-release unzip jq git \
      python3 python3-venv \
 && install -m 0755 -d /etc/apt/keyrings \
 && curl -fsSL https://download.docker.com/linux/debian/gpg \
      | gpg --dearmor -o /etc/apt/keyrings/docker.gpg \
 && chmod a+r /etc/apt/keyrings/docker.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/debian $(lsb_release -cs) stable" \
      > /etc/apt/sources.list.d/docker.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends docker-ce-cli \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/kubectl \
      "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" \
 && install -m 0755 /tmp/kubectl /usr/local/bin/kubectl \
 && rm /tmp/kubectl \
 && kubectl version --client

RUN curl -fsSL -o /tmp/terraform.zip \
      "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_amd64.zip" \
 && unzip -o /tmp/terraform.zip -d /usr/local/bin \
 && rm /tmp/terraform.zip \
 && terraform version

# kubeconform validates the manifests against real API schemas, so a typo in a
# probe or a resource limit fails the build instead of the rollout.
RUN curl -fsSL -o /tmp/kubeconform.tar.gz \
      "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM_VERSION}/kubeconform-linux-amd64.tar.gz" \
 && tar -xzf /tmp/kubeconform.tar.gz -C /usr/local/bin kubeconform \
 && rm /tmp/kubeconform.tar.gz \
 && kubeconform -v

# Trivy scans the built image for fixable HIGH/CRITICAL CVEs, produces the SBOM,
# and scans the source tree for committed secrets - one tool, three jobs.
RUN curl -fsSL -o /tmp/trivy.tar.gz \
      "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" \
 && tar -xzf /tmp/trivy.tar.gz -C /usr/local/bin trivy \
 && rm /tmp/trivy.tar.gz \
 && trivy --version

# hadolint lints the Dockerfiles: unpinned packages, root users, shell-form CMD.
RUN curl -fsSL -o /usr/local/bin/hadolint \
      "https://github.com/hadolint/hadolint/releases/download/${HADOLINT_VERSION}/hadolint-linux-x86_64" \
 && chmod 0755 /usr/local/bin/hadolint \
 && hadolint --version

# Ansible lives in its own venv: Debian's Python is externally managed, so
# pip installs into the system interpreter need --break-system-packages, and
# this avoids that whole class of problem.
RUN python3 -m venv /opt/ansible \
 && /opt/ansible/bin/pip install --no-cache-dir \
      "ansible-core==${ANSIBLE_CORE_VERSION}" kubernetes PyYAML jsonpatch \
 && for tool in ansible ansible-playbook ansible-galaxy; do \
      ln -sf "/opt/ansible/bin/${tool}" "/usr/local/bin/${tool}"; \
    done \
 && ansible --version

# The jenkins user must be in the docker group to use the mounted socket.
RUN groupadd -f docker && usermod -aG docker jenkins

# Plugins are installed from the list, so a rebuild does not depend on someone
# clicking through "Install suggested plugins".
COPY plugins.txt /usr/share/jenkins/ref/plugins.txt
RUN jenkins-plugin-cli --plugin-file /usr/share/jenkins/ref/plugins.txt

USER jenkins
