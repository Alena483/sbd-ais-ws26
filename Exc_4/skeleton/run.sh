#!/bin/sh

# todo
# docker build
# docker run db
# docker run orderservice
#!/bin/sh
set -e

#!/bin/sh


docker build -t orderservice .

docker rm -f orderdb orderservice 2>/dev/null || true
docker volume create orderdb-data
docker run -d --name orderdb --env-file debug.env -p 5555:5555 \
  -v orderdb-data:/var/lib/postgresql/18/docker postgres:18

until docker exec orderdb pg_isready -h 127.0.0.1 -p 5555 -U docker -d order; do
  sleep 1
done

docker run -d --name orderservice --env-file debug.env \
  --add-host=host.docker.internal:host-gateway \
  -e DB_HOST=host.docker.internal -p 3000:3000 orderservice