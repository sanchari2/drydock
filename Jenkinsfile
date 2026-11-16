pipeline {
    agent any

    options {
        timestamps()
        timeout(time: 30, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '10'))
        disableConcurrentBuilds()
    }

    parameters {
        string(name: 'DOCKERHUB_USER', defaultValue: 'sanchari8',
               description: 'Docker Hub account that owns the image')
        string(name: 'APP_NAME', defaultValue: 'drydock',
               description: 'Image name and Kubernetes app label')
        string(name: 'NAMESPACE', defaultValue: 'drydock',
               description: 'Kubernetes namespace to deploy into')
    }

    environment {
        IMAGE     = "${params.DOCKERHUB_USER}/${params.APP_NAME}"
        TAG       = "${env.BUILD_NUMBER}"
        NAMESPACE = "${params.NAMESPACE}"
    }

    stages {
        stage('Checkout') {
            steps {
                echo "Building ${IMAGE}:${TAG}"
                sh 'git rev-parse --short HEAD'
                sh 'ls -la'
            }
        }

        // A venv inside the Jenkins container, not a sibling container: bind-
        // mounting $PWD from inside Jenkins resolves against the *host* path and
        // silently mounts the wrong directory. A failing test stops the build
        // before any image exists.
        stage('Test') {
            steps {
                sh '''
                    python3 -m venv .venv
                    . .venv/bin/activate
                    pip install --quiet --disable-pip-version-check -r requirements-dev.txt
                    python -m pytest -q
                '''
                // Catch a malformed manifest before it reaches the cluster.
                sh 'kubeconform -strict -summary -ignore-missing-schemas k8s/'
            }
        }

        stage('Build Docker Image') {
            steps {
                sh 'docker build --build-arg APP_VERSION=$TAG -t $IMAGE:$TAG -t $IMAGE:latest .'
                sh 'docker images | grep $APP_NAME'
            }
        }

        stage('Push to Docker Hub') {
            steps {
                withCredentials([usernamePassword(
                    credentialsId: 'dockerhub-creds',
                    usernameVariable: 'DOCKER_USER',
                    passwordVariable: 'DOCKER_PASS'
                )]) {
                    sh 'echo $DOCKER_PASS | docker login -u $DOCKER_USER --password-stdin'
                    sh 'docker push $IMAGE:$TAG'
                    sh 'docker push $IMAGE:latest'
                }
            }
        }

        stage('Terraform Init & Apply') {
            steps {
                dir('terraform') {
                    sh 'terraform init -input=false'
                    sh 'terraform apply -auto-approve -input=false -var="namespace=$NAMESPACE"'
                }
            }
        }

        // Ansible applies the manifests and pins the Deployment to $TAG, so the
        // cluster runs the image this build produced rather than :latest.
        stage('Ansible Deploy') {
            steps {
                sh """
                    ansible-playbook ansible/deploy.yml \
                      -e image=$IMAGE \
                      -e image_tag=$TAG \
                      -e namespace=$NAMESPACE
                """
            }
        }

        // Two assertions, not a log dump: the cluster must run this build's
        // image, and the app must answer with this build's version. A pipeline
        // that goes green without checking either is a pipeline that lies.
        stage('Verify Deployment') {
            steps {
                sh 'kubectl get pods -n $NAMESPACE -l app=$APP_NAME -o wide'
                sh 'kubectl get svc,ingress -n $NAMESPACE'
                sh 'kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=120s'
                sh '''
                    set -eu
                    LIVE=$(kubectl -n "$NAMESPACE" get deployment "$APP_NAME" \
                      -o jsonpath='{.spec.template.spec.containers[0].image}')
                    if [ "$LIVE" != "$IMAGE:$TAG" ]; then
                      echo "cluster runs $LIVE, expected $IMAGE:$TAG"; exit 1
                    fi
                    echo "image check passed: $LIVE"
                '''
                // Parsed as JSON, not grepped: Flask emits compact JSON with no
                // space after the colon, so a string match is a trap.
                sh '''
                    set -eu
                    for attempt in $(seq 1 30); do
                      BODY=$(curl -fsS http://host.docker.internal:8081/api/info || true)
                      if [ -n "$BODY" ] && printf '%s' "$BODY" | python3 -c \
                        "import json,sys; sys.exit(0 if json.load(sys.stdin).get('version') == '$TAG' else 1)"; then
                        echo "smoke test passed: $BODY"
                        exit 0
                      fi
                      sleep 2
                    done
                    echo "smoke test failed: the app is not serving version $TAG"
                    curl -fsS http://host.docker.internal:8081/api/info || true
                    exit 1
                '''
            }
        }
    }

    post {
        success {
            echo "✅ Deployed ${IMAGE}:${TAG} — live at http://localhost:8081"
        }
        failure {
            echo '❌ Pipeline failed. Check the stage logs above.'
            sh 'kubectl get pods -n $NAMESPACE -o wide || true'
            sh 'kubectl describe pods -n $NAMESPACE -l app=$APP_NAME | tail -40 || true'
        }
        always {
            sh 'docker logout || true'
        }
    }
}
