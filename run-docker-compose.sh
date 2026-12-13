# Build images only if do not already exist
docker-compose up
# Build will force rebuild images
docker-compose up --build

# Rebuild and rerun the API Gateway (or any service) after making code changes. You can do this without stopping the other services.
# --build rebuilds the image from ../api-gateway, so your code changes are included.
# --no-deps restarts only the gateway and leaves the other containers running.
# -d runs it in the background.
docker-compose up -d --build --no-deps api-gateway

# Watch startup logs for the API Gateway
docker-compose logs -f api-gateway
