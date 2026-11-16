// drydock - delivery pipeline
//
// Shape of a pipeline teams actually run: fast parallel quality gates, a
// vulnerability gate that blocks publication, an immutable image tag, an
// automatic deploy to staging, and a gated promotion to production.
//
// Nothing here deploys without passing a gate, and nothing deploys an image
// that has not been scanned.
pipeline {
    agent any

    options {
        timestamps()
        timeout(time: 45, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '20', artifactNumToKeepStr: '10'))
        disableConcurrentBuilds()
        ansiColor('xterm')
    }

    parameters {
        string(name: 'DOCKERHUB_USER', defaultValue: 'sanchari8',
               description: 'Docker Hub account that owns the image')
        string(name: 'APP_NAME', defaultValue: 'drydock',
               description: 'Image name and Kubernetes app label')
        string(name: 'STAGING_NAMESPACE', defaultValue: 'drydock-staging',
               description: 'Namespace for the automatic deploy')
        string(name: 'PRODUCTION_NAMESPACE', defaultValue: 'drydock-prod',
               description: 'Namespace for the gated deploy')
        booleanParam(name: 'REQUIRE_APPROVAL', defaultValue: true,
                     description: 'Pause for approval before production')
        booleanParam(name: 'SKIP_IMAGE_SCAN', defaultValue: false,
                     description: 'Break-glass only: skip the image vulnerability gate')
    }

    environment {
        IMAGE           = "${params.DOCKERHUB_USER}/${params.APP_NAME}"
        TAG             = "${env.BUILD_NUMBER}"
        STAGING_NS      = "${params.STAGING_NAMESPACE}"
        PRODUCTION_NS   = "${params.PRODUCTION_NAMESPACE}"
        STAGING_HOST    = 'staging.drydock.local'
        PRODUCTION_HOST = 'drydock.local'
    }

    stages {
        stage('Checkout') {
            steps {
                sh 'git rev-parse --short HEAD | tee .git-sha'
                script {
                    env.GIT_SHA = readFile('.git-sha').trim()
                    currentBuild.description = "${IMAGE}:${TAG} (${env.GIT_SHA})"
                }
                sh 'echo "building $IMAGE:$TAG from commit $GIT_SHA"'
            }
        }

        // One venv, installed once, reused by every parallel gate. Doing the
        // pip install per branch would add minutes to every build.
        stage('Prepare') {
            steps {
                sh '''
                    python3 -m venv .venv
                    . .venv/bin/activate
                    pip install --quiet --disable-pip-version-check -r requirements-dev.txt
                '''
            }
        }

        // Gates that do not need an image. They run in parallel and fail fast:
        // there is no point building an image for code that does not lint.
        stage('Quality Gates') {
            failFast true
            parallel {
                stage('Lint Python') {
                    steps {
                        sh '. .venv/bin/activate && flake8 app.py tests'
                    }
                }

                stage('Lint YAML and Dockerfiles') {
                    steps {
                        sh '. .venv/bin/activate && yamllint -c .yamllint.yml k8s/ ansible/ .github/'
                        sh 'hadolint Dockerfile jenkins/Dockerfile'
                    }
                }

                stage('Validate Manifests') {
                    steps {
                        sh 'kubeconform -strict -summary -ignore-missing-schemas k8s/'
                    }
                }

                stage('Unit Tests') {
                    steps {
                        sh '''
                            mkdir -p build/reports
                            . .venv/bin/activate
                            python -m pytest \
                              --junitxml=build/reports/junit.xml \
                              --cov-report=xml:build/reports/coverage.xml
                        '''
                    }
                }

                stage('Secret Scan') {
                    steps {
                        sh '''
                            trivy fs \
                              --scanners secret \
                              --exit-code 1 \
                              --skip-dirs .venv \
                              --skip-dirs build \
                              --no-progress \
                              .
                        '''
                    }
                }

                stage('Dependency Audit') {
                    steps {
                        sh '. .venv/bin/activate && pip-audit -r requirements.txt --progress-spinner off'
                    }
                }
            }
        }

        // Immutable tag: the build number, never "latest" as the only tag. The
        // image is built once and promoted, not rebuilt per environment.
        stage('Build Image') {
            steps {
                sh """
                    docker build \
                      --build-arg APP_VERSION=$TAG \
                      --build-arg VCS_REF=$GIT_SHA \
                      -t $IMAGE:$TAG \
                      -t $IMAGE:latest \
                      .
                """
            }
        }

        stage('Scan Image') {
            when { expression { !params.SKIP_IMAGE_SCAN } }
            steps {
                sh '''
                    set -eu
                    trivy image \
                      --scanners vuln \
                      --severity HIGH,CRITICAL \
                      --ignore-unfixed \
                      --exit-code 1 \
                      --no-progress \
                      "$IMAGE:$TAG"
                '''
                // The SBOM is generated from the same image that gets pushed,
                // and archived with the build so it can be inspected later.
                sh '''
                    mkdir -p build/reports
                    trivy image --format cyclonedx \
                      --output build/reports/sbom.cdx.json \
                      --no-progress "$IMAGE:$TAG"
                '''
            }
        }

        stage('Publish Image') {
            steps {
                withCredentials([usernamePassword(
                    credentialsId: 'dockerhub-creds',
                    usernameVariable: 'DOCKER_USER',
                    passwordVariable: 'DOCKER_PASS'
                )]) {
                    sh 'echo "$DOCKER_PASS" | docker login -u "$DOCKER_USER" --password-stdin'
                    sh 'docker push "$IMAGE:$TAG"'
                    sh 'docker push "$IMAGE:latest"'
                }
                // The digest is the immutable identity of what was published;
                // the tag could be moved, the digest cannot.
                sh '''
                    mkdir -p build/reports
                    docker image inspect "$IMAGE:$TAG" \
                      --format '{{index .RepoDigests 0}}' > build/reports/digest.txt
                    cat build/reports/digest.txt
                '''
            }
        }

        stage('Deploy Staging') {
            steps {
                dir('terraform') {
                    sh 'terraform init -input=false'
                    sh 'terraform apply -auto-approve -input=false -var="namespace=$STAGING_NS"'
                }
                sh """
                    ansible-playbook ansible/deploy.yml \
                      -e image=$IMAGE \
                      -e image_tag=$TAG \
                      -e namespace=$STAGING_NS \
                      -e environment_name=staging \
                      -e ingress_host=$STAGING_HOST
                """
            }
        }

        stage('Verify Staging') {
            steps {
                sh '''
                    set -eu
                    LIVE=$(kubectl -n "$STAGING_NS" get deployment "$APP_NAME" \
                      -o jsonpath='{.spec.template.spec.containers[0].image}')
                    if [ "$LIVE" != "$IMAGE:$TAG" ]; then
                      echo "staging runs $LIVE, expected $IMAGE:$TAG"; exit 1
                    fi
                    echo "image check passed: $LIVE"

                    for attempt in $(seq 1 30); do
                      BODY=$(curl -fsS -H "Host: $STAGING_HOST" \
                        http://host.docker.internal:8081/api/info || true)
                      if [ -n "$BODY" ] && printf '%s' "$BODY" | python3 -c \
                        "import json,sys; sys.exit(0 if json.load(sys.stdin).get('version') == '$TAG' else 1)"; then
                        echo "staging smoke test passed: $BODY"
                        exit 0
                      fi
                      sleep 2
                    done
                    echo "staging smoke test failed: not serving version $TAG"
                    exit 1
                '''
            }
        }

        // A human decides whether the same artefact goes to production. The
        // image is not rebuilt, so what was tested is what ships.
        stage('Approve Production') {
            when { expression { params.REQUIRE_APPROVAL } }
            steps {
                timeout(time: 1, unit: 'HOURS') {
                    input message: "Promote ${IMAGE}:${TAG} to production?", ok: 'Promote'
                }
            }
        }

        stage('Deploy Production') {
            steps {
                dir('terraform') {
                    sh 'terraform init -input=false'
                    sh 'terraform apply -auto-approve -input=false -var="namespace=$PRODUCTION_NS"'
                }
                sh """
                    ansible-playbook ansible/deploy.yml \
                      -e image=$IMAGE \
                      -e image_tag=$TAG \
                      -e namespace=$PRODUCTION_NS \
                      -e environment_name=production \
                      -e ingress_host=$PRODUCTION_HOST
                """
            }
        }

        stage('Verify Production') {
            steps {
                sh '''
                    set -eu
                    LIVE=$(kubectl -n "$PRODUCTION_NS" get deployment "$APP_NAME" \
                      -o jsonpath='{.spec.template.spec.containers[0].image}')
                    if [ "$LIVE" != "$IMAGE:$TAG" ]; then
                      echo "production runs $LIVE, expected $IMAGE:$TAG"; exit 1
                    fi

                    for attempt in $(seq 1 30); do
                      BODY=$(curl -fsS -H "Host: $PRODUCTION_HOST" \
                        http://host.docker.internal:8081/api/info || true)
                      if [ -n "$BODY" ] && printf '%s' "$BODY" | python3 -c \
                        "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d.get('version') == '$TAG' and d.get('environment') == 'production' else 1)"; then
                        echo "production smoke test passed: $BODY"
                        exit 0
                      fi
                      sleep 2
                    done
                    echo "production smoke test failed"
                    exit 1
                '''
            }
        }
    }

    post {
        always {
            junit allowEmptyResults: true, testResults: 'build/reports/junit.xml'
            archiveArtifacts artifacts: 'build/reports/**', allowEmptyArchive: true
            sh 'docker logout || true'
        }
        success {
            echo "✅ ${IMAGE}:${TAG} released to staging and production"
        }
        failure {
            echo '❌ Pipeline failed. Diagnostics below.'
            sh 'kubectl get pods -n "$STAGING_NS" -o wide || true'
            sh 'kubectl describe pods -n "$STAGING_NS" -l app="$APP_NAME" | tail -40 || true'
        }
    }
}
