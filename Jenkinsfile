// CI/CD for the platform-pipeline demo.
//
// The Jenkins controller stays thin: every tool (Go, sonar-scanner, gitleaks,
// trivy) runs in its own container on the host docker daemon. Because Jenkins
// itself is a container, tool containers share the workspace via
// --volumes-from <jenkins-container> rather than a host path bind.

// Runs a command in a tool container that shares the Jenkins workspace.
def inTool(String image, String cmd, String extraArgs = '') {
    sh """docker run --rm -u 1000:1000 --volumes-from \$(hostname) \\
          --network platform-ci_default ${extraArgs} \\
          -w '${env.WORKSPACE}' ${image} sh -c '${cmd}'"""
}

def notifySlack(String state) {
    if (!env.SLACK_WEBHOOK_URL || env.SLACK_WEBHOOK_URL.contains('CHANGE/ME')) {
        echo 'SLACK_WEBHOOK_URL not configured — skipping notification.'
        return
    }
    def emoji = state == 'SUCCESS' ? ':white_check_mark:' : ':x:'
    writeFile file: 'slack-payload.json',
              text: groovy.json.JsonOutput.toJson([text: "${emoji} *platform-pipeline* #${env.BUILD_NUMBER} ${state} (tag `${env.TAG ?: 'n/a'}`) ${env.BUILD_URL}"])
    sh 'curl -fsS -X POST -H "Content-Type: application/json" -d @slack-payload.json "$SLACK_WEBHOOK_URL" || true'
}

pipeline {
    agent any

    options {
        timestamps()
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '20'))
        timeout(time: 45, unit: 'MINUTES')
    }

    triggers {
        // Fallback trigger; the Gitea webhook (git/notifyCommit) makes polling
        // near-instant after every push.
        pollSCM('H/2 * * * *')
    }

    environment {
        REGISTRY = 'localhost:5001'
        GO_IMAGE = 'golang:1.26'
    }

    stages {
        stage('Init') {
            steps {
                script {
                    env.TAG = sh(returnStdout: true, script: 'git rev-parse --short=8 HEAD').trim()
                    def msg = sh(returnStdout: true, script: 'git log -1 --pretty=%B').trim()
                    if (msg.contains('[skip ci]')) {
                        currentBuild.result = 'NOT_BUILT'
                        error('Release commit ([skip ci]) — nothing to build.')
                    }
                    echo "Building ${env.TAG}: ${msg}"
                }
            }
        }

        stage('Build') {
            steps {
                script {
                    inTool(env.GO_IMAGE, 'cd app && go vet ./... && go build ./...',
                           '-v go_mod_cache:/gomod -v go_build_cache:/gocache -e GOMODCACHE=/gomod -e GOCACHE=/gocache')
                }
            }
        }

        stage('Unit tests') {
            steps {
                script {
                    inTool(env.GO_IMAGE, 'cd app && go test -coverprofile=coverage.out ./...',
                           '-v go_mod_cache:/gomod -v go_build_cache:/gocache -e GOMODCACHE=/gomod -e GOCACHE=/gocache')
                }
            }
        }

        stage('Static analysis (SonarQube)') {
            steps {
                withSonarQubeEnv('sonar') {
                    script {
                        inTool('sonarsource/sonar-scanner-cli:latest', 'sonar-scanner',
                               "-e SONAR_HOST_URL='${env.SONAR_HOST_URL}' -e SONAR_TOKEN='${env.SONAR_AUTH_TOKEN}' -e SONAR_USER_HOME=/tmp/.sonar")
                    }
                }
            }
        }

        stage('Quality gate') {
            steps {
                timeout(time: 10, unit: 'MINUTES') {
                    waitForQualityGate abortPipeline: true
                }
            }
        }

        stage('Secret scan (Gitleaks)') {
            steps {
                sh """docker run --rm -u 1000:1000 --volumes-from \$(hostname) \\
                      -w '${env.WORKSPACE}' zricethezav/gitleaks:latest \\
                      detect --source=. --no-banner --redact --exit-code=1 --verbose"""
            }
        }

        stage('Build images') {
            steps {
                sh """
                    docker build --build-arg SERVICE=gateway --build-arg VERSION=${env.TAG} \\
                        -t ${env.REGISTRY}/platform/gateway:${env.TAG} app/
                    docker build --build-arg SERVICE=quotes --build-arg VERSION=${env.TAG} \\
                        -t ${env.REGISTRY}/platform/quotes:${env.TAG} app/
                """
            }
        }

        stage('SBOM (Syft)') {
            steps {
                sh """
                    docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \\
                        anchore/syft:latest docker:${env.REGISTRY}/platform/gateway:${env.TAG} \\
                        -o spdx-json > sbom-gateway-${env.TAG}.json
                    docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \\
                        anchore/syft:latest docker:${env.REGISTRY}/platform/quotes:${env.TAG} \\
                        -o spdx-json > sbom-quotes-${env.TAG}.json
                """
                archiveArtifacts artifacts: 'sbom-*.json', fingerprint: true
            }
        }

        stage('Vulnerability scan (Trivy)') {
            steps {
                sh """
                    docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \\
                        -v trivy_cache:/root/.cache aquasec/trivy:latest image \\
                        --severity HIGH,CRITICAL --exit-code 1 --ignore-unfixed \\
                        ${env.REGISTRY}/platform/gateway:${env.TAG}
                    docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \\
                        -v trivy_cache:/root/.cache aquasec/trivy:latest image \\
                        --severity HIGH,CRITICAL --exit-code 1 --ignore-unfixed \\
                        ${env.REGISTRY}/platform/quotes:${env.TAG}
                """
            }
        }

        stage('Push to registry') {
            steps {
                sh """
                    docker push ${env.REGISTRY}/platform/gateway:${env.TAG}
                    docker push ${env.REGISTRY}/platform/quotes:${env.TAG}
                """
            }
        }

        stage('Release (GitOps tag bump)') {
            steps {
                withCredentials([usernamePassword(credentialsId: 'gitea-creds',
                                                  usernameVariable: 'GIT_USER',
                                                  passwordVariable: 'GIT_PASS')]) {
                    sh '''
                        git config user.email jenkins@platform.local
                        git config user.name "jenkins (pipeline)"
                        sed -i -E "s|(newTag:).*|\\1 ${TAG}|" deploy/kustomization.yaml
                        if git diff --quiet -- deploy/; then
                            echo "Image tags already at ${TAG}; nothing to release."
                        else
                            git add deploy/kustomization.yaml
                            git commit -m "release: deploy ${TAG} [skip ci]"
                            git push "http://${GIT_USER}:${GIT_PASS}@gitea:3000/platform/platform-pipeline.git" HEAD:main
                        fi
                    '''
                }
            }
        }

        stage('Verify deployment (auto-rollback)') {
            steps {
                script {
                    // Gate: ArgoCD must sync the release commit to Synced+Healthy,
                    // then the app must answer through the cluster's NodePort.
                    // POSIX sh (dash), not bash — no $SECONDS, no arrays.
                    def rc = sh(returnStatus: true, script: '''
                        RELEASE_SHA=$(git rev-parse HEAD)
                        echo "Waiting for ArgoCD to converge on ${RELEASE_SHA} (up to 6 minutes)..."
                        for attempt in $(seq 1 36); do
                            read -r sync health rev <<EOF
$(kubectl -n argocd get application platform-app -o jsonpath='{.status.sync.status} {.status.health.status} {.status.sync.revision}' 2>/dev/null || echo "")
EOF
                            echo "  [${attempt}/36] sync=${sync:-?} health=${health:-?} rev=${rev:-?}"
                            if [ "$rev" = "$RELEASE_SHA" ] && [ "$sync" = "Synced" ] && [ "$health" = "Healthy" ]; then
                                if curl -fsS --max-time 3 http://platform-pipeline-control-plane:30080/healthz >/dev/null \
                                   && curl -fsS --max-time 3 http://platform-pipeline-control-plane:30080/api/quote | grep -q '"text"'; then
                                    echo "HEALTH GATE PASSED"
                                    exit 0
                                fi
                            fi
                            sleep 10
                        done
                        echo "HEALTH GATE FAILED (timeout)"
                        exit 1
                    ''')
                    if (rc != 0) {
                        withCredentials([usernamePassword(credentialsId: 'gitea-creds',
                                                          usernameVariable: 'GIT_USER',
                                                          passwordVariable: 'GIT_PASS')]) {
                            sh '''
                                echo "Rolling back: reverting the release commit."
                                git revert --no-edit HEAD
                                git push "http://${GIT_USER}:${GIT_PASS}@gitea:3000/platform/platform-pipeline.git" HEAD:main
                            '''
                        }
                        error("Post-deploy health gate FAILED for ${env.TAG} — release reverted; ArgoCD is rolling back to the previous image.")
                    }
                    echo "Deployment ${env.TAG} verified healthy."
                }
            }
        }
    }

    post {
        success { script { notifySlack('SUCCESS') } }
        failure { script { notifySlack('FAILURE') } }
    }
}
