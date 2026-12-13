# Currency Project Microservices

#### Currency Exchange Service
https://github.com/gaganichake/currency-exchange-service

#### Currency Conversion Service
https://github.com/gaganichake/currency-conversion-service

#### Naming Server
https://github.com/gaganichake/naming-server

#### API Gateway
https://github.com/gaganichake/api-gateway

# Docker commands

### Build a docker image with <name>:<tag>
`docker build -t project/app-name:1.0.0.RELEASE .`

* -t : Allocate a pseudo-TTY, which allows you to interact with the container via terminal

### Run a docker image

`docker run -p 5000:500 project/app-name:1.0.0.RELEASE`

* -p : port number. {Host Posr}:{Container Port}
* -d : Detached, run the container in the background
* --name : Name of the container. If not specified, docker will generate a random name for the container
* --rm : Automatically remove the container when it exits
* --network : Network name. If not specified, docker will create a default network for the container
* --restart=always : Automatically Start the application container when starting docker
* -m 512m : How much maximum memory you want to allocate to this container
* --cpu-quota: How much CPU Quota you want to allocate too this specific container. Max is 100%

### View docker logs
`Docker log`

### Show only running containers
`Docker container ls`

### Show running containers as well as stopped containers
`Docker container ls -a`

### Show all docker images
`Docker images`

### Stop a running container gracefully
`Docker container stop`

### Create tag for existing docker repository
`Docker tag project/app-name:1.0.0.RELEASE project/app-name:latest`

### Only download the image with “latest” tag. “latest” is default tag, if not specified
`Docker pull project/app-name`

### Search an image on Docker Hub
`Docker search mysql`

### Show difference layers of a docker image when created
`Docker image history < image ID or repository name>`

### Detailed in-depth information of an image
`Docker image inspect < image ID or repository name>`

### Remove a docker image from local machine - not from registry.
`Docker image remove < image ID or repository name>`

### Pause/unpause a running container
`Docker container pause < image ID or repository name>`

`Docker container unpause < image ID or repository name>`

### Detailed in-depth information of a container
`Docker container inspect < image ID or repository name>`

### Remove all stopped containers from local machine.
`Docker container prune`

### Remove all unused images, containers, networks and volumes from local machine.
`docker system prune -a --volumes`

### Show container logs
`Docker container log -f < image ID or repository name>`

### Stop a running container forcefully
`Docker container kill < image ID or repository name>`

### See all events happening behind the scene in a Docker environment
`Docker events`

### Display the running top processes of a running container - PID, Use, Time, Command
`Docker top < image ID or repository name>`

### Show all the stats of all running container - Container ID/Name, CPU, Memory Usage/Limit, I/O, PIDS
`Docker stats`

### See all resource being manager by docker system
`Docker system df`

# Kubernetes Commands

`kubectl version`

`kubectl create deployment hello-world-rest-api --image=in28min/hello-world-rest-api:0.0.1.RELEASE`

`kubectl expose deployment hello-world-rest-api --type=LoadBalancer --port=80`

#### Common Flags

* -f deployment.yaml: Points kubectl directly to your deployment manifest so it automatically reads the deployment's name and pod labels.
* --type: Determines how the service is exposed:
  * ClusterIP (Default): Exposes the service only inside the cluster.
  * NodePort: Exposes the service on each node's IP at a static port (30000–32767).
  * LoadBalancer: Provisions an external IP via a cloud provider's load balancer.
* --port: The port that the Kubernetes Service will listen on.
* --target-port: The port your container is actually listening on inside the pod (if omitted, it defaults to match --port).
* --name: (Optional) Gives the new Service a custom name instead of inheriting the Deployment's name.
* 
`kubectl get deployments` (or just deployment)

`kubectl scale deployment hello-world-rest-api --replicas=3`

`kubectl autoscale deployment hello-world-rest-api --max=10 --cpu-percent=70`

`kubectl edit deployment hello-world-rest-api #minReadySeconds: 15`

`kubectl delete deployment hello-world-rest-api `

`curl http://localhost:8080/`

`curl http://localhost:8080/hello-world`

`curl http://localhost:8080/hello-world-bean`

`kubectl get events` (or just event)

`kubectl get events --sort.by=.metadata.creationTimestamp`

`kubectl get pods` (or just pod or just po)

`kubectl get pods -o wide`

`kubectl explain pods`

`kubectl describe pod hello-world-rest-api-58ff5dd898-9trh2`

`kubectl delete pod hello-world-rest-api-58ff5dd898-62l9d`

`kubectl get services` (or just service or just svc)

`kubectl get service --all-namespaces`

`kubectl delete service hello-world-rest-api`

`kubectl get replicasets` (or just replicaset) (or just rs)

`kubectl get explain replicaset`

`kubectl get rs -o wide`

`kubectl set image deployment hello-world-rest-api hello-world-rest-api=DUMMY_IMAGE:TEST`

`kubectl set image deployment hello-world-rest-api hello-world-rest-api=in28min/hello-world-rest-api:0.0.2.RELEASE`

`kubectl get componentstatuses`

# Working in gcloud shell with Hello World Rest API

`gcloud container clusters get-credentials in28minutes-cluster --zone us-central1-a --project solid-course-258105`

#### If you are not using gcloud shell, you can still use the below commands to create deployment and service in your local kubernetes cluster (minikube or docker desktop)

`kubectl create deployment hello-world-rest-api --image=in28min/hello-world-rest-api:0.0.1.RELEASE`

`kubectl expose deployment hello-world-rest-api --type=LoadBalancer --port=8080`

`kubectl set image deployment hello-world-rest-api hello-world-rest-api=DUMMY_IMAGE:TEST`

`kubectl get events --sort-by=.metadata.creationTimestamp`

`kubectl set image deployment hello-world-rest-api hello-world-rest-api=in28min/hello-world-rest-api:0.0.2.RELEASE`

`kubectl get events --sort-by=.metadata.creationTimestamp`

`kubectl get componentstatuses`

`kubectl get pods --all-namespaces`

`kubectl set image deployment hello-world-rest-api hello-world-rest-api=in28min/hello-world-rest-api:0.0.2.RELEASE`

`kubectl get events --sort-by=.metadata.creationTimestamp`

`kubectl get pods -o wide`

`kubectl delete pod hello-world-rest-api-67c79fd44f-n6c7l`

`kubectl get pods -o wide`

`kubectl delete pod hello-world-rest-api-67c79fd44f-8bhdt`

# Working in gcloud shell with Currency Apps microservices

`gcloud container clusters get-credentials in28minutes-cluster --zone us-central1-c --project solid-course-258105`

#### If you are not using gcloud shell, you can still use the below commands to create deployment and service in your local kubernetes cluster (minikube or docker desktop)

`docker login`

`docker push in28min/mmv2-currency-exchange-service:0.0.11-SNAPSHOT`

`docker push in28min/mmv2-currency-conversion-service:0.0.11-SNAPSHOT`
#### Pushing images to docker hub is required, because gcloud shell will pull the images from docker hub to create deployments and services in kubernetes cluster.
#### However, if you are using minikube or docker desktop, you can use the images from your local docker repository without pushing to docker hub.

`kubectl create deployment currency-exchange --image=in28min/mmv2-currency-exchange-service:0.0.11-SNAPSHOT`

`kubectl expose deployment currency-exchange --type=LoadBalancer --port=8000`

##### If you already have a deployment.yaml file, you can use the below command to create deployment and service in one go.
`kubectl expose -f deployment.yaml --type=LoadBalancer --port=8000 --target-port=8000`

`kubectl get svc`

`kubectl get services`

`kubectl get pods`

`kubectl get po`

`kubectl get replicaset`

`kubectl get rs`

`kubectl get all`

`kubectl create deployment currency-conversion --image=in28min/mmv2-currency-conversion-service:0.0.11-SNAPSHOT`

`kubectl expose deployment currency-conversion --type=LoadBalancer --port=8100`

`kubectl get svc --watch`

# Using YAML for configuration for deployment and service (Best Practice)

`kubectl get deployments`

`kubectl get deployment currency-exchange -o yaml >> deployment.yaml `

`kubectl get service currency-exchange -o yaml >> service.yaml`

(You may move all content of service.yaml at the end of deployment.yaml and delete service.yaml)

(You can generate that YAML without applying it by adding `--dry-run=client -o yaml`)

(In deployment.yaml update replicas: 1 to   replicas: 2)

`kubectl diff -f deployment.yaml`

`kubectl apply -f deployment.yaml`

(After executing 'apply', if you see a warning or error, simple delete the old deployments using label)

(Labels helps you delete pods, deployments, services, replicasets all at once)

`kubectl delete all -l app=currency-exchange`

`kubectl delete all -l app=currency-conversion`

`kubectl apply -f deployment.yaml`

`kubectl logs currency-exchange-9fc6f979b-2gmn8`

`kubectl logs -f currency-exchange-9fc6f979b-2gmn8 `

# Using ConfigMap YAML for environment variables

`kubectl create configmap currency-conversion --from-literal=CURRENCY_EXCHANGE_URI=http://currency-exchange`

`kubectl get configmap`

`kubectl get configmap currency-conversion -o yaml >> configmap.yaml`

(You may move all content of configmap.yaml at the end of deployment.yaml and delete configmap.yaml)

`watch -n 0.1 curl http://34.66.241.150:8100/currency-conversion-feign/from/USD/to/INR/quantity/10`

# Rollout history

`docker push in28min/mmv2-currency-conversion-service:0.0.12-SNAPSHOT`

`docker push in28min/mmv2-currency-exchange-service:0.0.12-SNAPSHOT`

`kubectl rollout history deployment currency-conversion`

`kubectl rollout history deployment currency-exchange`

`kubectl rollout undo deployment currency-exchange --to-revision=1`

# Auto Scaling

`kubectl autoscale deployment currency-exchange --min=1 --max=3 --cpu-percent=5 `

`kubectl get hpa` (Horizontal Pod Autoscaler)

`kubectl top pod`

`kubectl top nodes`

`kubectl delete hpa currency-exchange`

`kubectl diff -f deployment.yaml`

`kubectl apply -f deployment.yaml`
