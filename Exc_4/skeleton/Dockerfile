  # todo
FROM golang:1.27 AS builder
WORKDIR /app
COPY . /app
RUN sed -i 's/\r$//' scripts/build-application.sh && chmod +x scripts/build-application.sh && ./scripts/build-application.sh

FROM alpine
COPY --from=builder /app/ordersystem /ordersystem
EXPOSE 3000
ENTRYPOINT ["/ordersystem"]