// Pipeline BDCC Bank, execute par l'instance Jenkins privee (infra/terraform/jenkins.tf).
// Les variables PROJECT, VAULT_ID, OCIR_PREFIX, CLUSTER_ID, IMAGE_PLATFORM... sont definies par JCasC.
pipeline {
    agent any

    options {
        timestamps()
        disableConcurrentBuilds()
        timeout(time: 60, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '20'))
    }

    parameters {
        booleanParam(name: 'DEPLOY', defaultValue: false,
                     description: 'Branche main : deployer sur OKE apres la publication des images (validation manuelle).')
    }

    environment {
        IMAGE_TAG = "${env.GIT_COMMIT}"
        TF_PLUGIN_CACHE_DIR = "${env.JENKINS_HOME}/.terraform.d/plugin-cache"
    }

    stages {
        stage('Tests back-end') {
            steps {
                sh './mvnw -B -ntp test'
            }
            post {
                always {
                    junit allowEmptyResults: true, testResults: '**/target/surefire-reports/*.xml'
                }
            }
        }

        stage('Validation de l\'infrastructure') {
            parallel {
                stage('Terraform') {
                    steps {
                        sh 'mkdir -p "$TF_PLUGIN_CACHE_DIR"'
                        dir('infra/terraform') {
                            sh '''
                                terraform fmt -check -recursive
                                terraform init -backend=false -input=false
                                terraform validate
                            '''
                        }
                    }
                }
                stage('Helm') {
                    steps {
                        sh '''
                            helm lint deploy/helm/bdcc-bank
                            helm template bdcc deploy/helm/bdcc-bank > /dev/null
                            helm lint deploy/helm/bdcc-bank --set monitoring.enabled=true --set logging.enabled=true
                            helm template bdcc deploy/helm/bdcc-bank --set monitoring.enabled=true --set logging.enabled=true > /dev/null
                        '''
                    }
                }
                stage('Docker Compose') {
                    steps {
                        sh '''
                            docker compose -f docker-compose.yml -f docker-compose.observability.yml config --quiet
                            docker compose -f docker-compose.oci.yml --env-file .env.example --profile app config --quiet
                        '''
                    }
                }
            }
        }

        stage('Images (OCIR)') {
            when { branch 'main' }
            steps {
                sh 'bash scripts/ci/publish-images.sh'
            }
        }

        stage('Déploiement sur OKE') {
            when {
                allOf {
                    branch 'main'
                    expression { return params.DEPLOY }
                }
            }
            steps {
                timeout(time: 30, unit: 'MINUTES') {
                    input message: "Déployer ${env.GIT_COMMIT.take(12)} sur le cluster OKE ?", ok: 'Déployer'
                }
                sh 'bash scripts/ci/deploy.sh'
            }
        }
    }

    post {
        cleanup {
            cleanWs()
        }
    }
}
